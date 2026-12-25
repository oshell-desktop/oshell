#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (c) 2026 OShell contributors

"""Build catalogued macOS apps, then produce DMG or PKG + DMG files.
Never installs an app or replaces the developer's dist/OShell.app.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
import platform
from pathlib import Path
import plistlib
import shutil
import subprocess
import time
from release_targets import TARGETS, RELEASE_FLAVORS
import installer_metadata
import build_local_terminal
import build_bastion_ssh
import code_signing
import release_compilation
import release_helpers

ROOT = Path(__file__).resolve().parent.parent
WORK = ROOT / 'work/release'
OUT = ROOT / 'dist/installers'
LOG = ROOT / 'validation'
INFO = plistlib.loads((ROOT/'scripts/Info.plist').read_bytes())
INCLUDE_TESTS = False
VERSION = INFO['CFBundleShortVersionString']
PROGRAMS = release_compilation.PROGRAMS


def run(args, *, log=None, env=None, cwd=ROOT):
    if log:
        with (LOG/log).open('wb') as output:
            subprocess.run(list(map(str,args)),cwd=cwd,env=env,stdout=output,stderr=subprocess.STDOUT,check=True)
    else: subprocess.run(list(map(str,args)),cwd=cwd,env=env,check=True)

def output(args):
    return subprocess.check_output(list(map(str,args)),text=True).strip()

def core_check_command(binaries, native):
    if native in binaries:
        return [binaries[native]/'OShellCoreChecks']
    if native == 'arm64' and 'x86_64' in binaries:
        # Validate Intel-only targets on Apple Silicon without skipping their checks.
        return ['/usr/bin/arch', '-x86_64', binaries['x86_64']/'OShellCoreChecks']
    raise RuntimeError('Core checks require a native target or x86_64 via Rosetta on Apple Silicon')

def build_swift(flavor, arch, minimum):
    return release_compilation.build_swift(ROOT, LOG, run, flavor, arch, minimum, INCLUDE_TESTS)

def build_lrzsz(arch, minimum):
    return release_helpers.build_lrzsz(ROOT, WORK, run, arch, minimum)

def macho(path):
    if not path.is_file() or path.is_symlink(): return False
    with path.open('rb') as f: return f.read(4) in [b'\xcf\xfa\xed\xfe',b'\xfe\xed\xfa\xcf',b'\xca\xfe\xba\xbe',b'\xbe\xba\xfe\xca']

def assemble(flavor, arches, minimum, binaries, helpers, timings=None):
    if len(arches) != 1: raise ValueError('Only single-architecture apps are supported')
    started = time.monotonic()
    app = WORK/flavor/'OShell.app'
    if app.exists(): shutil.rmtree(app)
    contents=app/'Contents'; resources=contents/'Resources'
    resources.mkdir(parents=True)
    for name, relative in PROGRAMS.items():
        target=contents/relative; target.parent.mkdir(parents=True,exist_ok=True)
        shutil.copy2(binaries[arches[0]]/name,target)
    ssh_started = time.monotonic()
    build_bastion_ssh.build(WORK, arches[0], minimum, contents)
    ssh_elapsed = time.monotonic() - ssh_started
    if timings is not None: timings['bastion_ssh_s'] = round(ssh_elapsed, 2)
    for name in ['lrz','lsz']:
        target=contents/'Helpers'/name
        shutil.copy2(helpers[arches[0]]/name,target)
    (contents/'Helpers/rz').symlink_to('lrz'); (contents/'Helpers/sz').symlink_to('lsz')
    for bundle in binaries[arches[0]].glob('*.bundle'):
        shutil.copytree(bundle,resources/bundle.name)
    info=dict(INFO,LSMinimumSystemVersion=minimum)
    if INCLUDE_TESTS:
        info['OShellTestHarness'] = True
        for key in ('CFBundleDocumentTypes','UTExportedTypeDeclarations','NSServices','NSDockTilePlugIn'): info.pop(key, None)
    (contents/'Info.plist').write_bytes(plistlib.dumps(info))
    bridge=contents/'Helpers/OShell-FileZilla.app'
    bridge_info=plistlib.loads((ROOT/'scripts/FileZilla-Info.plist').read_bytes());bridge_info['LSMinimumSystemVersion']=minimum
    (bridge/'Contents/Info.plist').write_bytes(plistlib.dumps(bridge_info))
    for source,name in [(ROOT/'LICENSE','OShell-LICENSE.txt'),(ROOT/'THIRD_PARTY_NOTICES.txt','THIRD_PARTY_NOTICES.txt'),(ROOT/'Vendor/SwiftTerm/LICENSE','SwiftTerm-LICENSE.txt'),(helpers[arches[0]].parent/'COPYING','lrzsz-COPYING.txt'),(ROOT/'Vendor/lrzsz-0.12.20.tar.gz','lrzsz-0.12.20.tar.gz')]: shutil.copy2(source,resources/name)
    shutil.copy2(ROOT/'shell-integration/oshell-integration.sh',resources/'oshell-integration.sh')
    shutil.copy2(ROOT/'Vendor/ColorSchemes/LICENSE',resources/'ColorSchemes-LICENSE.txt')
    # Generate from the canonical drawing code, never reuse an older app icon.
    run(['swift',ROOT/'scripts/icon.swift',WORK/'OShell.iconset'])
    run(['iconutil','-c','icns',WORK/'OShell.iconset','-o',resources/'OShell.icns'])
    run(['python3',ROOT/'scripts/build_dock_tile_plugin.py',WORK,arches[0],minimum,contents])
    entries=[]
    for path in sorted(contents.rglob('*')):
        if not macho(path):continue
        actual=output(['lipo','-archs',path]).split()
        assert set(arches).issubset(actual),(path,actual)
        if path.relative_to(contents).parts[0] != 'Frameworks':
            # Preserve external symbols and Swift/ObjC runtime metadata; remove
            # local linker names as well as debug maps before signing the app.
            run(['xcrun','strip','-S','-x',path],log='package-strip-last.log')
        if path != contents/'MacOS/OShell':
            run(['codesign','--force','--sign','-',path],log='package-codesign-last.log')
        entries.append({'path':str(path.relative_to(app)),'architectures':arches,'build':output(['vtool','-show-build',path]),'libraries':output(['otool','-L',path])})
    run(['codesign','--force','--sign','-',bridge],log='package-codesign-last.log')
    run(['python3',ROOT/'scripts/embed-sparkle.py',app,*arches],log=f'package-{flavor}-sparkle.log')
    if not INCLUDE_TESTS:
        build_local_terminal.build(app.parent, arches[0], minimum, binary=binaries[arches[0]]/'oTerm')
        oterm_app = app.with_name(build_local_terminal.APP_NAME)
        run(['codesign','--verify','--deep','--strict',oterm_app])
        run(['python3',ROOT/'scripts/check-public-source.py','--app',oterm_app],log=f'package-{flavor}-oterm-privacy.log')
    run(['python3',ROOT/'scripts/sign-app.py',app],log='package-codesign-last.log')
    run(['codesign','--verify','--deep','--strict',app])
    for path in (contents/'Frameworks/Sparkle.framework').rglob('*'):
        if macho(path): entries.append({'path':str(path.relative_to(app)),'architectures':arches,'build':output(['vtool','-show-build',path]),'libraries':output(['otool','-L',path])})
    run(['python3',ROOT/'scripts/check-public-source.py','--app',app],log=f'package-{flavor}-privacy.log')
    (LOG/f'package-{flavor}-binaries.json').write_text(json.dumps(entries,indent=2))
    if timings is not None:
        timings['assemble_and_sign_s'] = round((time.monotonic() - started) - ssh_elapsed, 2)
    return app


def create_ulmo_dmg(stage, source_dir, destination, volname, flavor, tag):
    """Two-step UDRO -> ULMO compression removes unreferenced UDIF gaps and shrinks downloads."""
    temp_udro = stage / f'.{tag}-temp.udro.dmg'
    if temp_udro.exists():
        temp_udro.unlink()
    try:
        run(['hdiutil', 'create', '-ov', '-format', 'UDRO', '-fs', 'HFS+', '-volname', volname, '-srcfolder', source_dir, temp_udro],
            log=f'package-{flavor}-{tag}-udro.log')
        if destination.exists():
            destination.unlink()
        run(['hdiutil', 'convert', temp_udro, '-format', 'ULMO', '-o', destination],
            log=f'package-{flavor}-{tag}-ulmo.log')
    finally:
        if temp_udro.exists():
            temp_udro.unlink()
    run(['hdiutil', 'verify', destination], log=f'package-{flavor}-{tag}-verify.log')


def package(flavor, arches, minimum, app, package_format="both", timings=None):
    if plistlib.loads((app/'Contents/Info.plist').read_bytes()).get('OShellTestHarness'):
        raise ValueError('Test applications cannot be packaged for release')
    run(['python3',ROOT/'scripts/check-public-source.py','--app',app],log=f'package-{flavor}-privacy.log')
    assert (app/'Contents/Resources/OShell-LICENSE.txt').read_bytes()==(ROOT/'LICENSE').read_bytes(), 'Rebuild the app with the project license before packaging'

    oterm_app = app.with_name(build_local_terminal.APP_NAME)
    if not oterm_app.is_dir():
        raise ValueError(f'Missing companion application next to OShell.app: {oterm_app}')

    signature = code_signing.metadata(plistlib.loads((app/'Contents/Info.plist').read_bytes()))
    signing_label = '固定自签名证书' if signature['signing'] == 'self-signed' else '开发用 ad-hoc 签名'
    suffix=TARGETS[flavor].suffix
    base=f'OShell-{VERSION}-{suffix}'
    oterm_base=f'oTerm-{VERSION}-{suffix}'
    stage=WORK/flavor
    archlist=','.join(arches)
    artifacts=[]
    if package_format == 'both':
        payload=stage/'payload'
        if payload.exists(): shutil.rmtree(payload)
        payload.mkdir()
        shutil.copytree(app,payload/'OShell.app',dirs_exist_ok=True,symlinks=True)
        shutil.copytree(oterm_app,payload/build_local_terminal.APP_NAME,symlinks=True)
        component=stage/'component.plist'
        run(['pkgbuild','--analyze','--root',payload,component],log=f'package-{flavor}-analyze.log')
        components=plistlib.loads(component.read_bytes())
        for item in components:item['BundleIsRelocatable']=False;item['BundleIsVersionChecked']=False;item['BundleOverwriteAction']='upgrade'
        component.write_bytes(plistlib.dumps(components))
        part=stage/'OShell-component.pkg'
        run(['pkgbuild','--compression','legacy','--root',payload,'--component-plist',component,'--identifier','app.oshell.mac','--version',VERSION,'--install-location','/Applications',part],log=f'package-{flavor}-component.log')
        distribution=stage/'Distribution.xml'
        distribution.write_text(f'''<?xml version="1.0" encoding="utf-8"?>
    <installer-gui-script minSpecVersion="2">
    <title>OShell {VERSION}</title>
    <options customize="never" require-scripts="false" rootVolumeOnly="true" hostArchitectures="{archlist}"/>
    <domains enable_anywhere="false" enable_currentUserHome="false" enable_localSystem="true"/>
    <volume-check><allowed-os-versions><os-version min="{minimum}"/></allowed-os-versions></volume-check>
    <choices-outline><line choice="default"/></choices-outline>
    <choice id="default" title="OShell"><pkg-ref id="app.oshell.mac"/></choice>
    <pkg-ref id="app.oshell.mac" version="{VERSION}" onConclusion="none">OShell-component.pkg</pkg-ref>
    </installer-gui-script>
    ''')
        pkg=OUT/(base+'.pkg')
        run(['productbuild','--distribution',distribution,'--package-path',stage,pkg],log=f'package-{flavor}-product.log')
        artifacts.append(pkg)

    t0 = time.monotonic()
    image=stage/'image'
    if image.exists(): shutil.rmtree(image)
    image.mkdir()
    shutil.copytree(app,image/'OShell.app',dirs_exist_ok=True,symlinks=True)
    if not (image/'Applications').is_symlink():(image/'Applications').symlink_to('/Applications')
    pkg_hint='，或使用同版本 PKG 安装' if package_format == 'both' else ''
    (image/'安装说明.txt').write_text(f'OShell {VERSION}\n适用：macOS {minimum} 或更新版本；架构 {archlist}。\n把 OShell.app 拖入 Applications{pkg_hint}。\n如需独立本地终端 oTerm，可下载同版本 {oterm_base}.dmg，或在「OShell → 设置 → 更新」中一键安装和更新。\n各版本使用同一个应用及会话目录，只需安装适合本机的一种。\n本包使用{signing_label}，未进行 Developer ID 签名或 Apple 公证。\n构建校验不等同于最低系统的实际运行验证。\n包内 release-manifest.json 记录构建信息；SHA256SUMS.txt 校验包内文件，不包含外层 DMG 自身。\n')
    installer_metadata.write(image, version=VERSION, build=str(INFO['CFBundleVersion']), flavor=flavor, minimum=minimum, architectures=arches, source_root=ROOT, app_name='OShell.app')
    dmg=OUT/(base+'.dmg')
    create_ulmo_dmg(stage, image, dmg, f'OShell {VERSION}', flavor, 'dmg')
    artifacts.append(dmg)
    if timings is not None: timings['dmg_oshell_s'] = round(time.monotonic() - t0, 2)

    t1 = time.monotonic()
    oterm_image=stage/'oterm-image'
    if oterm_image.exists(): shutil.rmtree(oterm_image)
    oterm_image.mkdir()
    shutil.copytree(oterm_app,oterm_image/build_local_terminal.APP_NAME,dirs_exist_ok=True,symlinks=True)
    if not (oterm_image/'Applications').is_symlink():(oterm_image/'Applications').symlink_to('/Applications')
    (oterm_image/'安装说明.txt').write_text(f'oTerm {VERSION}（OShell 独立本地终端）\n适用：macOS {minimum} 或更新版本；架构 {archlist}。\n把 oTerm.app 拖入 Applications 即可使用。\n主题、字体、窗口尺寸等终端偏好与更新管理均在 OShell 的「设置」中统一配置。\n本包使用{signing_label}，未进行 Developer ID 签名或 Apple 公证。\n构建校验不等同于最低系统的实际运行验证。\n包内 release-manifest.json 记录构建信息；SHA256SUMS.txt 校验包内文件，不包含外层 DMG 自身。\n')
    installer_metadata.write(oterm_image, version=VERSION, build=str(INFO['CFBundleVersion']), flavor=flavor, minimum=minimum, architectures=arches, source_root=ROOT, app_name=build_local_terminal.APP_NAME)
    oterm_dmg=OUT/(oterm_base+'.dmg')
    create_ulmo_dmg(stage, oterm_image, oterm_dmg, f'oTerm {VERSION}', flavor, 'oterm-dmg')
    artifacts.append(oterm_dmg)
    if timings is not None: timings['dmg_oterm_s'] = round(time.monotonic() - t1, 2)
    return artifacts


def write_timing_summary(flavor, timings):
    (LOG/f'package-{flavor}-timings.json').write_text(json.dumps(timings, indent=2) + '\n')
    lines = [f'### Build timings ({flavor})', '', '| Stage | Seconds |', '| --- | ---: |']
    for key, value in timings.items():
        lines.append(f'| `{key}` | {value:.2f} |')
    text = '\n'.join(lines) + '\n'
    print(f'Timings ({flavor}): ' + ', '.join(f'{k}={v:.2f}s' for k, v in timings.items()), flush=True)
    summary = os.environ.get('GITHUB_STEP_SUMMARY')
    if summary:
        with Path(summary).open('a') as stream:
            stream.write('\n' + text + '\n')

def main():
    global INCLUDE_TESTS, WORK
    parser=argparse.ArgumentParser();parser.add_argument('--flavor',choices=[*TARGETS, 'all'],default='all');parser.add_argument('--repository',help='Public GitHub owner/repo to embed as the default update source');parser.add_argument('--apps-only',action='store_true');parser.add_argument('--package-only',action='store_true');parser.add_argument('--format',choices=['both','dmg'],default='both');parser.add_argument('--test-core',action='store_true');parser.add_argument('--tests',action='store_true',help='Include isolated UI tests; requires --apps-only');args=parser.parse_args()
    if args.tests and not args.apps_only: parser.error('--tests requires --apps-only; test apps are never release packages')
    INCLUDE_TESTS = args.tests
    if INCLUDE_TESTS: WORK = ROOT/'work/test-release'
    if args.apps_only and args.package_only: parser.error('--apps-only and --package-only are mutually exclusive')
    if args.test_core and args.package_only: parser.error('--test-core requires a source build')
    if args.repository:
        import re
        if not re.fullmatch(r'[A-Za-z0-9]+(?:-[A-Za-z0-9]+)*/[A-Za-z0-9_.-]+',args.repository): parser.error('Repository must be owner/repo')
        INFO['OShellUpdateRepository']=args.repository
    WORK.mkdir(parents=True,exist_ok=True);OUT.mkdir(parents=True,exist_ok=True);LOG.mkdir(exist_ok=True)
    artifacts=[]
    for flavor in (RELEASE_FLAVORS if args.flavor == 'all' else [args.flavor]):
        target=TARGETS[flavor];arches=list(target.architectures);minimum=target.minimum
        timings = {}
        flavor_started = time.monotonic()
        if args.package_only:
            app=WORK/flavor/'OShell.app'
            run(['codesign','--verify','--deep','--strict',app])
        else:
            t_swift = time.monotonic()
            binaries={a:build_swift(flavor,a,minimum) for a in arches}
            timings['swift_build_s'] = round(time.monotonic() - t_swift, 2)
            def build_and_assemble():
                t_lrzsz = time.monotonic()
                helpers={a:build_lrzsz(a,minimum) for a in arches}
                timings['lrzsz_s'] = round(time.monotonic() - t_lrzsz, 2)
                return assemble(flavor,arches,minimum,binaries,helpers,timings=timings)
            if args.test_core:
                def run_core():
                    t_core = time.monotonic()
                    run(core_check_command(binaries, platform.machine()),log=f'package-{flavor}-core.log')
                    timings['core_checks_s'] = round(time.monotonic() - t_core, 2)
                with ThreadPoolExecutor(max_workers=2) as pool:
                    core_future = pool.submit(run_core)
                    assemble_future = pool.submit(build_and_assemble)
                    app = assemble_future.result()
                    core_future.result()
            else:
                app = build_and_assemble()
        print('Built application:',app,flush=True)
        if not args.apps_only:artifacts+=package(flavor,arches,minimum,app,args.format,timings=timings)
        timings['total_s'] = round(time.monotonic() - flavor_started, 2)
        write_timing_summary(flavor, timings)
    if artifacts:
        checksum=OUT/'SHA256SUMS.txt'
        packaged = sorted([*OUT.glob('OShell-*'), *OUT.glob('oTerm-*')])
        checksum.write_text(''.join(f'{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.name}\n' for p in packaged if p.suffix in ['.pkg','.dmg']))
        for p in artifacts:print('Package:',p,flush=True)

if __name__=='__main__':main()
