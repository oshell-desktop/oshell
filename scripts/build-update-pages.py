#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (c) 2026 OShell contributors
"""Publishable static metadata from a complete public Release; no private signing key needed."""
import argparse, base64, html, json, plistlib, re
from pathlib import Path
import xml.etree.ElementTree as ET
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
from release_targets import TARGETS, RELEASE_FLAVORS
import oterm_update

ROOT = Path(__file__).resolve().parent.parent
NS = '{http://www.andymatuschak.org/xml-namespaces/sparkle}'

def document(release, repository, public_key, flavors=None, targets=None):
    if not re.fullmatch(r'[A-Za-z0-9]+(?:-[A-Za-z0-9]+)*/[A-Za-z0-9_.-]+', repository) or repository.split('/')[-1] in ('.', '..'):
        raise ValueError('Invalid repository')
    tag = release.get('tag_name', '')
    if release.get('draft') is not False or release.get('prerelease') is not False or not re.fullmatch(r'v\d+\.\d+\.\d+', tag):
        raise ValueError('A published stable Release is required')
    targets = TARGETS if targets is None else targets
    key = Ed25519PublicKey.from_public_bytes(base64.b64decode(public_key, validate=True))
    platforms, builds = {}, set()
    if flavors is None: flavors = RELEASE_FLAVORS
    for flavor in flavors:
        target = targets[flavor]
        matches = re.findall(r'<!-- oshell-update-v1:' + re.escape(target.suffix) + r':([A-Za-z0-9+/=]+) -->', release.get('body', ''))
        if len(matches) != 1: raise ValueError('Exactly one signed feed per platform is required')
        signed = base64.b64decode(matches[0], validate=True)
        marker = signed.rfind(b'<!-- sparkle-signatures:')
        if len(signed) > 32768 or marker < 1: raise ValueError('Missing signed feed trailer')
        trailer = re.fullmatch(rb'<!-- sparkle-signatures:\s*edSignature: ([A-Za-z0-9+/=]+)\s*length: ([0-9]+)\s*-->\s*', signed[marker:])
        if not trailer or int(trailer[2]) != marker: raise ValueError('Invalid signed feed length')
        key.verify(base64.b64decode(trailer[1], validate=True), signed[:marker])
        if b'<!DOCTYPE' in signed.upper() or b'<!ENTITY' in signed.upper(): raise ValueError('External XML entities are forbidden')
        items = ET.fromstring(signed).findall('./channel/item')
        if len(items) != 1: raise ValueError('Expected one update item')
        item = items[0]; build = item.findtext(NS + 'version', '')
        if not re.fullmatch(r'[1-9][0-9]{0,17}', build) or item.findtext(NS + 'shortVersionString') != tag[1:] or item.findtext(NS + 'minimumSystemVersion') != target.minimum:
            raise ValueError('Signed version/platform mismatch')
        builds.add(build)
        enclosures = item.findall('enclosure')
        name = f'OShell-{tag[1:]}-{target.suffix}.dmg'
        url = f'https://github.com/{repository}/releases/download/{tag}/{name}'
        if len(enclosures) != 1: raise ValueError('Expected one installer')
        enclosure = enclosures[0]
        assets = [a for a in release.get('assets', []) if a.get('name') == name]
        if len(assets) != 1 or assets[0].get('state') != 'uploaded' or assets[0].get('browser_download_url') != url:
            raise ValueError('Missing or incomplete Release asset')
        size = assets[0].get('size')
        if type(size) is not int or size <= 0 or enclosure.get('url') != url or enclosure.get('length') != str(size) or len(base64.b64decode(enclosure.get(NS + 'edSignature', ''), validate=True)) != 64:
            raise ValueError('Installer differs from signed metadata')
        platforms[target.suffix] = dict(file=name, size=size, signedFeed=matches[0])
    if len(builds) != 1: raise ValueError('Mixed build numbers')
    return dict(format='OShell.static-updates.v1', repository=repository, version=tag[1:], build=builds.pop(), platforms=platforms)


def oterm_document(release, repository, public_key, flavors=None, targets=None, required=False, expected_build=None):
    if not re.fullmatch(r'[A-Za-z0-9]+(?:-[A-Za-z0-9]+)*/[A-Za-z0-9_.-]+', repository) or repository.split('/')[-1] in ('.', '..'):
        raise ValueError('Invalid repository')
    tag = release.get('tag_name', '')
    if release.get('draft') is not False or release.get('prerelease') is not False or not re.fullmatch(r'v\d+\.\d+\.\d+', tag):
        raise ValueError('A published stable Release is required')
    targets = TARGETS if targets is None else targets
    if flavors is None: flavors = RELEASE_FLAVORS
    body = release.get('body', '')
    has_markers = bool(oterm_update.find_markers(body))
    has_assets = any(str(a.get('name', '')).startswith('oTerm-') and str(a.get('name', '')).endswith('.dmg') for a in release.get('assets', []))
    if not has_markers and not has_assets:
        if required:
            raise ValueError('Signed oTerm metadata and assets are required')
        return None
    platforms, builds = {}, set()
    for flavor in flavors:
        target = targets[flavor]
        matches = oterm_update.find_markers(body, target.suffix)
        if len(matches) != 1:
            raise ValueError('Exactly one signed oTerm entry per platform is required')
        encoded = matches[0]
        payload = oterm_update.verify_envelope(encoded, public_key)
        name = oterm_update.artifact_name(tag[1:], target.suffix)
        url = f'https://github.com/{repository}/releases/download/{tag}/{name}'
        assets = [a for a in release.get('assets', []) if a.get('name') == name]
        if len(assets) != 1 or assets[0].get('state') != 'uploaded' or assets[0].get('browser_download_url') != url:
            raise ValueError('Missing or incomplete oTerm Release asset')
        size = assets[0].get('size')
        if type(size) is not int or size <= 0:
            raise ValueError('Invalid oTerm Release asset size')
        oterm_update.validate_payload(
            payload,
            repository=repository,
            tag=tag,
            version=tag[1:],
            build=expected_build,
            suffix=target.suffix,
            minimum=target.minimum,
            file_name=name,
            size=size,
        )
        builds.add(payload['build'])
        platforms[target.suffix] = dict(file=name, size=size, sha256=payload['sha256'], signedMetadata=encoded)
    if len(builds) != 1:
        raise ValueError('Mixed oTerm build numbers')
    return dict(format=oterm_update.STATIC_FORMAT, repository=repository, version=tag[1:], build=builds.pop(), platforms=platforms)


def write_site(value, output, migration=None, oterm=None):
    if output.exists() and any(output.iterdir()): raise ValueError('Pages output must be empty')
    (output/'updates').mkdir(parents=True, exist_ok=True)
    (output/'updates/latest.json').write_text(json.dumps(migration or value, indent=2) + '\n')
    (output/'updates/macos15.json').write_text(json.dumps(value, indent=2) + '\n')
    if oterm is not None:
        (output/'updates/oterm-macos15.json').write_text(json.dumps(oterm, indent=2) + '\n')
    (output/'.nojekyll').write_text('')
    repo = html.escape(value['repository'], quote=True); version = html.escape(value['version'])
    links = ''.join(f'<li><a href="https://github.com/{repo}/releases/download/v{version}/{html.escape(item["file"], quote=True)}">OShell ({html.escape(platform)})</a></li>' for platform,item in value['platforms'].items())
    if oterm is not None:
        links += ''.join(f'<li><a href="https://github.com/{repo}/releases/download/v{version}/{html.escape(item["file"], quote=True)}">oTerm ({html.escape(platform)})</a></li>' for platform,item in oterm['platforms'].items())
    oterm_link = ' · <a href="updates/oterm-macos15.json">oTerm 更新信息</a>' if oterm is not None else ''
    (output/'index.html').write_text(f'''<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>OShell 更新服务</title><style>body{{font:16px system-ui;max-width:720px;margin:64px auto;padding:0 24px;line-height:1.7}}a{{color:#b74b15}}</style><h1>OShell 更新服务</h1><p>当前版本：{version}。此站点提供签名更新信息；安装包保存在 GitHub Releases。</p><ul>{links}</ul><p><a href="https://github.com/{repo}">项目主页</a> · <a href="updates/latest.json">更新信息</a>{oterm_link}</p></html>\n''')

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--release', type=Path, required=True); parser.add_argument('--repository', required=True)
    parser.add_argument('--migration-release', type=Path)
    parser.add_argument('--output', type=Path, required=True); parser.add_argument('--info', type=Path, default=ROOT/'scripts/Info.plist')
    args = parser.parse_args()
    release_data = json.loads(args.release.read_text())
    public_key = plistlib.loads(args.info.read_bytes())['SUPublicEDKey']
    value = document(release_data, args.repository, public_key)
    oterm = oterm_document(release_data, args.repository, public_key, expected_build=value['build'])
    migration = None
    if args.migration_release:
        import update_migration, sys
        migration = update_migration.document(json.loads(args.migration_release.read_text()), args.repository,
            public_key, sys.modules[__name__])
    write_site(value, args.output, migration, oterm=oterm)
    print('Verified and generated static update site:', value['version'], 'build', value['build'], 'platforms', len(value['platforms']), 'oterm', len(oterm['platforms']) if oterm else 0)
if __name__ == '__main__': main()
