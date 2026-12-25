#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (c) 2026 OShell contributors
"""Read-only package/image validation. Does not install or launch the payload."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from release_targets import TARGETS, RELEASE_FLAVORS
import installer_metadata
import build_local_terminal
import code_signing

ROOT = Path(__file__).resolve().parent.parent

def run(args):
    return subprocess.run(list(map(str, args)), capture_output=True, text=True, check=True).stdout

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def version_parts(value):
    return tuple((list(map(int, value.split('.'))) + [0, 0, 0])[:3])

def verify_deployment(relative, deployment, minimum):
    assert deployment, (str(relative), 'missing deployment target')
    expected = version_parts(minimum)
    versions = [version_parts(value) for value in deployment]
    # Upstream frameworks may support older systems. Our binaries must carry
    # the declared floor, so stale pre-migration products cannot pass validation.
    if relative.parts[0] == 'Frameworks':
        assert all(value <= expected for value in versions), (str(relative), deployment, minimum)
    else:
        assert all(value == expected for value in versions), (str(relative), deployment, minimum)


def macho_uuids(path):
    output = run(['dwarfdump', '--uuid', path])
    uuids = {}
    for line in output.splitlines():
        match = re.match(r'^UUID:\s+([0-9A-Fa-f-]+)\s+\(([^)]+)\)\s+', line.strip())
        if match:
            uuids[match.group(2)] = match.group(1).upper()
    assert uuids, (str(path), 'missing Mach-O UUID')
    return uuids


def verify_distinct_uuids(host_uuids, oterm_uuids, expected_arches):
    expected = set(expected_arches)
    assert set(host_uuids) == expected, ('OShell UUID architectures mismatch', host_uuids, expected_arches)
    assert set(oterm_uuids) == expected, ('oTerm UUID architectures mismatch', oterm_uuids, expected_arches)
    overlap = set(host_uuids.values()) & set(oterm_uuids.values())
    assert not overlap, f'OShell and oTerm share Mach-O UUID(s): {sorted(overlap)}'

def verify_macho_tree(bundle, target):
    contents = bundle/'Contents'
    for item in contents.rglob('*'):
        if not item.is_file() or item.is_symlink():
            continue
        with item.open('rb') as stream:
            magic = stream.read(4)
        if magic not in [b'\xcf\xfa\xed\xfe', b'\xfe\xed\xfa\xcf', b'\xca\xfe\xba\xbe', b'\xbe\xba\xfe\xca']:
            continue
        assert set(run(['lipo', '-archs', item]).split()) == set(target.architectures), (str(item), 'wrong Mach-O architecture')
        build = run(['vtool', '-show-build', item])
        deployment = re.findall(r'^\s*minos\s+(\d+(?:\.\d+)*)', build, re.M) + re.findall(r'cmd LC_VERSION_MIN_MACOSX\s+cmdsize \d+\s+version (\d+(?:\.\d+)*)', build)
        verify_deployment(item.relative_to(contents), deployment, target.minimum)


def verify_oterm(launcher, staged_oterm, target, expected, host_info, host_app=None):
    launcher_contents = launcher/'Contents'
    launcher_info = plistlib.loads((launcher_contents/'Info.plist').read_bytes())
    assert launcher_info['CFBundleName'] == launcher_info['CFBundleDisplayName'] == 'oTerm'
    assert launcher_info['CFBundleExecutable'] == build_local_terminal.EXECUTABLE
    assert launcher_info['CFBundleIdentifier'] == build_local_terminal.IDENTIFIER
    assert launcher_info['OShellHostBundleIdentifier'] == expected['CFBundleIdentifier']
    assert launcher_info['OShellOwnsLocalWindows'] is True
    assert isinstance(launcher_info.get('NSLocalNetworkUsageDescription'), str) and launcher_info['NSLocalNetworkUsageDescription'].strip(), 'oTerm Info.plist must declare NSLocalNetworkUsageDescription'
    assert expected['OShellLocalTerminalBundleIdentifier'] == launcher_info['CFBundleIdentifier']
    assert (launcher_contents/'Frameworks/Sparkle.framework/Sparkle').is_file()
    for key in ('CFBundleVersion', 'CFBundleShortVersionString'):
        assert launcher_info[key] == expected[key]
    assert launcher_info['LSMinimumSystemVersion'] == target.minimum
    assert launcher_info.get('NSDockTilePlugIn') == 'OTermDockTilePlugin.docktileplugin'
    executable = launcher_contents/'MacOS'/build_local_terminal.EXECUTABLE
    oterm_plugin = launcher_contents/'PlugIns/OTermDockTilePlugin.docktileplugin/Contents/MacOS/OTermDockTilePlugin'
    for mode in ('local-terminal', 'workspace', 'focus-workspace', 'preferences'):
        assert (launcher_contents/'Resources'/(mode+'.oshellwindow')).read_text().strip() == mode
    for resource in [executable, oterm_plugin, launcher_contents/'Resources'/launcher_info['CFBundleIconFile']]:
        assert digest(resource) == digest(staged_oterm/resource.relative_to(launcher))
    if host_app is not None:
        verify_distinct_uuids(macho_uuids(host_app/'Contents/MacOS/OShell'), macho_uuids(executable), target.architectures)
    verify_macho_tree(launcher, target)
    run(['codesign', '--verify', '--deep', '--strict', launcher])
    assert code_signing.metadata(launcher_info) == code_signing.metadata(host_info)
    if launcher_info.get(code_signing.MARKER): code_signing.verify(launcher)
    elif __import__('os').environ.get('OSHELL_REQUIRE_FIXED_SIGNING') == '1': raise ValueError('Official oTerm installer is not signed with the pinned certificate')


def verify_app(candidate, staged, target, expected, launcher=None):
    info = plistlib.loads((candidate/'Contents/Info.plist').read_bytes())
    assert not (candidate/'Contents/Resources/LocalTerminal.zip').exists(), 'OShell.app must not embed LocalTerminal.zip after split packaging'
    assert 'OShellLocalTerminalArchiveSHA256' not in info, 'OShell Info.plist must not carry embedded LocalTerminal archive digest'
    assert not info.get('OShellTestHarness'), 'Release payload contains developer test hooks'
    assert info.get('OShellSupportsPreferencesLauncher') is True, 'OShell Info.plist must advertise OShellSupportsPreferencesLauncher'
    assert isinstance(info.get('NSLocalNetworkUsageDescription'), str) and info['NSLocalNetworkUsageDescription'].strip(), 'OShell Info.plist must declare NSLocalNetworkUsageDescription'
    for key in ['CFBundleShortVersionString', 'CFBundleVersion']:
        assert info[key] == expected[key], (key, 'stale app metadata')
    assert info['LSMinimumSystemVersion'] == target.minimum
    assert info.get('NSDockTilePlugIn') == 'OShellDockTilePlugin.docktileplugin'
    bridge = plistlib.loads((candidate/'Contents/Helpers/OShell-FileZilla.app/Contents/Info.plist').read_bytes())
    assert bridge['LSMinimumSystemVersion'] == target.minimum
    for resource in ['OShell-LICENSE.txt', 'OShell.icns', 'oshell-integration.sh', 'THIRD_PARTY_NOTICES.txt', 'ColorSchemes-LICENSE.txt', 'Sparkle-LICENSE.txt']:
        assert digest(candidate/'Contents/Resources'/resource) == digest(staged/'Contents/Resources'/resource)
    for relative in ['MacOS/OShell', 'MacOS/OShell-ZOC', 'Helpers/OShell-MCP', 'Helpers/OShellAskpass', 'Helpers/OShell-SSH', 'Helpers/OShellProxy', 'Helpers/lrz', 'Helpers/lsz', 'Helpers/OShell-FileZilla.app/Contents/MacOS/OShell-FileZilla', 'PlugIns/OShellDockTilePlugin.docktileplugin/Contents/MacOS/OShellDockTilePlugin']:
        item = candidate/'Contents'/relative
        assert set(run(['lipo', '-archs', item]).split()) == set(target.architectures), (relative, 'wrong architecture')
        assert digest(item) == digest(staged/'Contents'/relative), (relative, 'stale payload')
    verify_macho_tree(candidate, target)
    run(['codesign', '--verify', '--deep', '--strict', candidate])
    if info.get(code_signing.MARKER): code_signing.verify(candidate)
    elif __import__('os').environ.get('OSHELL_REQUIRE_FIXED_SIGNING') == '1': raise ValueError('Official installer is not signed with the pinned certificate')
    if launcher is not None:
        verify_oterm(launcher, staged.with_name(build_local_terminal.APP_NAME), target, expected, info, host_app=candidate)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--flavor', action='append', choices=list(TARGETS))
    parser.add_argument('--format', choices=['both', 'dmg'], default='both')
    parser.add_argument('--app-only', action='store_true', help='Validate staged apps without creating/installing packages')
    args = parser.parse_args()
    out = ROOT/'dist/installers'
    expected = plistlib.loads((ROOT/'scripts/Info.plist').read_bytes())
    version = expected['CFBundleShortVersionString']
    results = []
    for flavor in args.flavor or RELEASE_FLAVORS:
        target = TARGETS[flavor]
        staged = ROOT/'work/release'/flavor/'OShell.app'
        staged_oterm = staged.with_name(build_local_terminal.APP_NAME)
        pkg = out/f'OShell-{version}-{target.suffix}.pkg'
        dmg = out/f'OShell-{version}-{target.suffix}.dmg'
        oterm_dmg = out/f'oTerm-{version}-{target.suffix}.dmg'
        verify_app(staged, staged, target, expected, launcher=staged_oterm)
        if not args.app_only:
            with tempfile.TemporaryDirectory(prefix='oshell-installer-verify-') as directory:
                temporary = Path(directory)
                if args.format == 'both':
                    expanded = temporary/'expanded'
                    run(['pkgutil', '--expand-full', pkg, expanded])
                    app = next(expanded.rglob('OShell.app'))
                    distribution = ET.parse(expanded/'Distribution').getroot()
                    assert distribution.find('.//os-version').attrib['min'] == target.minimum
                    assert set(distribution.find('options').attrib['hostArchitectures'].split(',')) == set(target.architectures)
                    verify_app(app, staged, target, expected, launcher=app.with_name(build_local_terminal.APP_NAME))
                mount = temporary/'mount-oshell'; mount.mkdir()
                attached = False
                try:
                    run(['hdiutil', 'attach', '-nobrowse', '-readonly', '-mountpoint', mount, dmg]); attached = True
                    assert not (mount/build_local_terminal.APP_NAME).exists(), 'OShell DMG must not contain oTerm.app'
                    assert not (mount/'oTerm.zip').exists(), 'OShell DMG must not contain oTerm.zip'
                    verify_app(mount/'OShell.app', staged, target, expected)
                    assert (mount/'Applications').is_symlink()
                    installer_metadata.verify(mount, version=version, build=str(expected['CFBundleVersion']), flavor=flavor, minimum=target.minimum, architectures=target.architectures, app_name='OShell.app')
                finally:
                    if attached:
                        run(['hdiutil', 'detach', mount])
                oterm_mount = temporary/'mount-oterm'; oterm_mount.mkdir()
                oterm_attached = False
                try:
                    run(['hdiutil', 'attach', '-nobrowse', '-readonly', '-mountpoint', oterm_mount, oterm_dmg]); oterm_attached = True
                    assert not (oterm_mount/'OShell.app').exists(), 'oTerm DMG must not contain OShell.app'
                    host_info = plistlib.loads((staged/'Contents/Info.plist').read_bytes())
                    verify_oterm(oterm_mount/build_local_terminal.APP_NAME, staged_oterm, target, expected, host_info, host_app=staged)
                    assert (oterm_mount/'Applications').is_symlink()
                    installer_metadata.verify(oterm_mount, version=version, build=str(expected['CFBundleVersion']), flavor=flavor, minimum=target.minimum, architectures=target.architectures, app_name=build_local_terminal.APP_NAME)
                finally:
                    if oterm_attached:
                        run(['hdiutil', 'detach', oterm_mount])
        result = dict(flavor=flavor, passed=True, version=version, build=expected['CFBundleVersion'], minimumOS=target.minimum,
                      **code_signing.metadata(plistlib.loads((staged/'Contents/Info.plist').read_bytes())),
                      architectures=sorted(target.architectures), signaturesVerified=True, allMachOMinimumsVerified=True, distinctAppUUIDs=True)
        if not args.app_only:
            result.update(dmg=dmg.name, dmgSHA256=digest(dmg), payloadMatchesStagedApp=True,
                          otermDmg=oterm_dmg.name, otermDmgSHA256=digest(oterm_dmg), otermPayloadMatchesStagedApp=True)
            if args.format == 'both': result['pkg'] = pkg.name
        results.append(result)
        print(flavor, 'app checks passed' if args.app_only else 'installer payload checks passed', flush=True)
    if not args.app_only:
        for line in (out/'SHA256SUMS.txt').read_text().splitlines():
            expected_hash, name = line.split('  ', 1)
            assert Path(name).name == name and digest(out/name) == expected_hash
    (ROOT/'validation').mkdir(exist_ok=True)
    (ROOT/'validation/package-installers-verification.json').write_text(json.dumps({'passed': True, 'packages': results}, indent=2))
    print('All checks passed')

if __name__ == '__main__':
    main()
