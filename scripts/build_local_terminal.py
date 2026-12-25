#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Package the shared terminal implementation as an independent Dock application."""
import argparse
import hashlib
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile

import code_signing
import build_dock_tile_plugin

ROOT = Path(__file__).resolve().parent.parent
APP_NAME = 'oTerm.app'
IDENTIFIER = 'app.oshell.local-terminal'
EXECUTABLE = 'oTerm'
LOCAL_NETWORK_USAGE = 'oTerm 需要访问本地网络，以允许你在本地终端中通过 ssh、curl、ping、nc 等命令连接局域网主机或本机服务。'


def macho_uuids(path):
    output = subprocess.check_output(['dwarfdump', '--uuid', str(path)], text=True)
    uuids = {}
    for line in output.splitlines():
        match = re.match(r'^UUID:\s+([0-9A-Fa-f-]+)\s+\(([^)]+)\)\s+', line.strip())
        if match:
            uuids[match.group(2)] = match.group(1).upper()
    if not uuids:
        raise ValueError(f'Unable to read Mach-O UUID from {path}')
    return uuids


def build(directory, architecture, minimum, host=None, binary=None):
    contents = (host or directory/'OShell.app')/'Contents'
    host_binary = contents/'MacOS/OShell'
    if subprocess.check_output(['lipo', '-archs', host_binary], text=True).split() != [architecture]:
        raise ValueError('The terminal and workspace architectures must match')
    source_binary = Path(binary) if binary is not None else None
    if source_binary is None or source_binary.is_symlink() or not source_binary.is_file():
        raise ValueError('An independently compiled oTerm executable (--binary) is required')
    if subprocess.check_output(['lipo', '-archs', source_binary], text=True).split() != [architecture]:
        raise ValueError('The compiled oTerm binary architecture does not match the target architecture')
    info = plistlib.loads((ROOT/'scripts/Info.plist').read_bytes())
    directory.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=directory, prefix='.oshell-build-') as raw:
        stage = Path(raw)
        app = stage/APP_NAME
        resources = app/'Contents/Resources'
        resources.mkdir(parents=True)
        target_binary = app/'Contents/MacOS'/EXECUTABLE
        target_binary.parent.mkdir()
        metadata = dict(CFBundleName=APP_NAME[:-4], CFBundleDisplayName=APP_NAME[:-4],
                        CFBundleIdentifier=IDENTIFIER, CFBundleExecutable=EXECUTABLE,
                        CFBundlePackageType='APPL', CFBundleIconFile='LocalTerminal.icns',
                        NSDockTilePlugIn='OTermDockTilePlugin.docktileplugin',
                        OShellHostBundleIdentifier=info['CFBundleIdentifier'], OShellOwnsLocalWindows=True,
                        NSLocalNetworkUsageDescription=LOCAL_NETWORK_USAGE,
                        NSHighResolutionCapable=True, NSPrincipalClass='NSApplication',
                        NSAppTransportSecurity=dict(NSAllowsLocalNetworking=True),
                        CFBundleShortVersionString=info['CFBundleShortVersionString'],
                        CFBundleVersion=info['CFBundleVersion'], LSMinimumSystemVersion=minimum)
        (app/'Contents/Info.plist').write_bytes(plistlib.dumps(metadata))
        for mode in ('local-terminal', 'workspace', 'focus-workspace', 'preferences'):
            (resources/(mode+'.oshellwindow')).write_text(mode+'\n')
        iconset = stage/'LocalTerminal.iconset'
        subprocess.run(['swift', ROOT/'scripts/icon.swift', iconset, '--local-terminal'], check=True)
        subprocess.run(['iconutil', '-c', 'icns', iconset, '-o', resources/'LocalTerminal.icns'], check=True)
        shutil.copy2(source_binary, target_binary)
        subprocess.run(['xcrun', 'strip', '-S', '-x', target_binary], check=True)
        host_uuids = macho_uuids(host_binary)
        term_uuids = macho_uuids(target_binary)
        if architecture not in host_uuids or architecture not in term_uuids:
            raise ValueError(f'Missing Mach-O UUID for architecture {architecture}')
        if set(host_uuids.values()) & set(term_uuids.values()):
            raise ValueError(f'oTerm and OShell must have distinct Mach-O UUIDs: {host_uuids} vs {term_uuids}')
        shutil.copytree(contents/'Frameworks', app/'Contents/Frameworks', symlinks=True)
        for item in (contents/'Resources').iterdir():
            if item.suffix == '.bundle': shutil.copytree(item, resources/item.name, symlinks=True)
            elif item.name != 'LocalTerminal.zip' and not (item.suffix == '.icns' and item.name.startswith('OShell')):
                shutil.copy2(item, resources/item.name)
        build_dock_tile_plugin.build(directory, architecture, minimum, app/'Contents', local_terminal=True)
        helpers = app/'Contents/Helpers'
        helpers.mkdir()
        for name in ('lrz', 'lsz', 'rz', 'sz'):
            shutil.copy2(contents/'Helpers'/name, helpers/name, follow_symlinks=False)
        code_signing.sign_app(app)
        target = directory/APP_NAME
        if target.exists() and plistlib.loads((target/'Contents/Info.plist').read_bytes())['CFBundleIdentifier'] != IDENTIFIER:
            raise ValueError(f'Another application already uses {target}')
        subprocess.run([sys.executable, ROOT/'scripts/install-local-app.py', app, target], check=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directory', type=Path)
    parser.add_argument('architecture', choices=['arm64', 'x86_64'])
    parser.add_argument('minimum')
    parser.add_argument('--host', type=Path)
    parser.add_argument('--binary', type=Path, required=True)
    args = parser.parse_args()
    build(args.directory.resolve(), args.architecture, args.minimum, args.host, args.binary.resolve())
