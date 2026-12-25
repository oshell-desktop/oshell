#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (c) 2026 OShell contributors
"""Keep the transferred repository's original Pages clients updating securely."""
import argparse
import base64
import copy
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import xml.etree.ElementTree as ET
import oterm_update
import update_migration as M
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives import serialization

ROOT = Path(__file__).resolve().parent.parent
SPEC = importlib.util.spec_from_file_location('update_pages', ROOT/'scripts/build-update-pages.py')
PAGES = importlib.util.module_from_spec(SPEC); SPEC.loader.exec_module(PAGES)
CURRENT = 'oshell-desktop/oshell'
LEGACY = 'arnolixi/oshell'
FLAVORS = PAGES.RELEASE_FLAVORS
NS = PAGES.NS
ET.register_namespace('sparkle', NS[1:-1])


def signed_xml(encoded, key, *, url, minimum):
    tree = ET.fromstring(base64.b64decode(encoded, validate=True))
    tree.find('./channel/item/enclosure').set('url', url)
    tree.find('./channel/item/'+NS+'minimumSystemVersion').text = minimum
    data = ET.tostring(tree, encoding='utf-8', xml_declaration=True)
    signature = base64.b64encode(key.sign(data)).decode()
    return base64.b64encode(data + f'<!-- sparkle-signatures:\nedSignature: {signature}\nlength: {len(data)}\n-->\n'.encode()).decode()


def signed_oterm(encoded, key, *, repository, url):
    payload, _, _ = oterm_update.parse_envelope(encoded)
    updated = dict(payload, repository=repository, url=url)
    return oterm_update.sign_payload(updated, key)


def prepare(release, public, key, *, flavors=FLAVORS, require_oterm=False):
    actual = base64.b64encode(key.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)).decode()
    if actual != public: raise ValueError('Signing key differs from the pinned update public key')
    current = PAGES.document(release, CURRENT, public, flavors=flavors)
    current_oterm = PAGES.oterm_document(release, CURRENT, public, flavors=flavors, required=require_oterm, expected_build=current['build'])
    old_release = legacy_release_payload(release, current, current_oterm, key)
    legacy = PAGES.document(old_release, LEGACY, public, flavors=[f for f in FLAVORS if PAGES.TARGETS[f].suffix in current['platforms']])
    legacy_oterm = PAGES.oterm_document(old_release, LEGACY, public, flavors=[f for f in FLAVORS if PAGES.TARGETS[f].suffix in current['platforms']], required=current_oterm is not None, expected_build=legacy['build'])
    return release['body'], current, legacy, current_oterm, legacy_oterm


def gh(*args):
    return subprocess.check_output(['gh', *args], text=True)


def legacy_release_payload(release, current, current_oterm, key):
    old = copy.deepcopy(release); old['body'] = ''
    for flavor in FLAVORS:
        target = PAGES.TARGETS[flavor]
        if target.suffix not in current['platforms']: continue
        platform = current['platforms'][target.suffix]
        url = f'https://github.com/{LEGACY}/releases/download/{release["tag_name"]}/{platform["file"]}'
        encoded = signed_xml(platform['signedFeed'], key, url=url, minimum=target.minimum)
        old['body'] += '<!-- oshell-update-v1:' + target.suffix + ':' + encoded + ' -->\n'
        if current_oterm is not None and target.suffix in current_oterm['platforms']:
            oterm_platform = current_oterm['platforms'][target.suffix]
            oterm_url = f'https://github.com/{LEGACY}/releases/download/{release["tag_name"]}/{oterm_platform["file"]}'
            oterm_encoded = signed_oterm(oterm_platform['signedMetadata'], key, repository=LEGACY, url=oterm_url)
            old['body'] += oterm_update.marker_comment(target.suffix, oterm_encoded) + '\n'
    for asset in old['assets']:
        asset['browser_download_url'] = asset['browser_download_url'].replace('/'+CURRENT+'/', '/'+LEGACY+'/')
    return old


def legacy_document(release, current, public, key):
    old = legacy_release_payload(release, current, None, key)
    flavors = [flavor for flavor in FLAVORS if PAGES.TARGETS[flavor].suffix in current['platforms']]
    return PAGES.document(old, LEGACY, public, flavors=flavors)


def prepare_local(output, tag, public, key):
    manifest_path = output/'release-manifest.json'
    manifest = json.loads(manifest_path.read_text())
    if manifest['tag'] != tag: raise ValueError('Release tag mismatch')
    release = dict(tag_name=tag,draft=False,prerelease=False,body=(output/'RELEASE_NOTES.md').read_text(),assets=[])
    for path in output.glob('*.dmg'):
        if path.is_symlink(): raise ValueError('Installer must not be a symlink')
        release['assets'].append(dict(name=path.name,size=path.stat().st_size,state='uploaded',browser_download_url=f'https://github.com/{CURRENT}/releases/download/{tag}/{path.name}'))
    expected = (
        {f'OShell-{tag[1:]}-{PAGES.TARGETS[flavor].suffix}.dmg' for flavor in FLAVORS}
        | {oterm_update.artifact_name(tag[1:], PAGES.TARGETS[flavor].suffix) for flavor in FLAVORS}
    )
    extras = M.validate_manifest(manifest, manifest, output)
    expected |= {name for name in extras if name.endswith('.dmg')}
    if {asset['name'] for asset in release['assets']} != expected or manifest.get('compatibilityAliases'):
        raise ValueError('Future releases must contain exactly four split DMGs (two OShell + two oTerm); filename aliases are not allowed')
    expected_suffixes = {PAGES.TARGETS[flavor].suffix for flavor in FLAVORS}
    markers = set(re.findall(r'<!-- oshell-update-v1:([^:]+):', release['body']))
    oterm_markers = {suffix for suffix, _ in oterm_update.find_markers(release['body'])}
    if markers != expected_suffixes or oterm_markers != expected_suffixes:
        raise ValueError('Future releases require signed metadata for exactly two OShell DMGs and two oTerm DMGs')
    _,current,legacy,current_oterm,legacy_oterm = prepare(release,public,key,require_oterm=True)
    # Verify all existing artifacts, but never alter release notes, manifests,
    # checksums or installers. Only the separate Pages output may be generated.
    for platform in current['platforms'].values():
        data = (output/platform['file']).read_bytes()
        item = ET.fromstring(base64.b64decode(platform['signedFeed'])).find('./channel/item/enclosure')
        key.public_key().verify(base64.b64decode(item.get(NS+'edSignature'),validate=True),data)
        if len(data) != platform['size']: raise ValueError('Installer size mismatch')
    for platform in current_oterm['platforms'].values():
        data = (output/platform['file']).read_bytes()
        if len(data) != platform['size'] or hashlib.sha256(data).hexdigest() != platform['sha256']:
            raise ValueError('oTerm installer size or checksum mismatch')
    return current,legacy,current_oterm,legacy_oterm


def prepare_existing(release, tag, public, key):
    # Only republish the current platform catalog; leave historical assets intact.
    if release['tag_name'] != tag: raise ValueError('Only Latest may update compatibility Pages')
    _,current,legacy,current_oterm,legacy_oterm = prepare(release,public,key,require_oterm=False)
    return current,legacy,current_oterm,legacy_oterm


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--tag', required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--private-key', type=Path)
    parser.add_argument('--release-output',type=Path,help='Read and verify the staged DMGs; generate Pages only without modifying release files')
    args = parser.parse_args()
    if args.output.exists(): raise ValueError('Choose a new output directory')
    if args.private_key:
        if args.private_key.is_symlink() or args.private_key.stat().st_mode & 0o077: raise ValueError('Key file must be private (0600)')
        secret = args.private_key.read_bytes().strip()
    else: secret = os.environ.pop('OSHELL_UPDATE_SIGNING_KEY', '').strip().encode()
    key = Ed25519PrivateKey.from_private_bytes(base64.b64decode(secret, validate=True))
    public = plistlib.loads((ROOT/'scripts/Info.plist').read_bytes())['SUPublicEDKey']
    actual = base64.b64encode(key.public_key().public_bytes(serialization.Encoding.Raw,serialization.PublicFormat.Raw)).decode()
    if actual != public: raise ValueError('Signing key differs from the pinned update public key')
    if args.release_output:
        current,legacy,current_oterm,legacy_oterm = prepare_local(args.release_output,args.tag,public,key)
    else:
        # Existing releases may be immutable: only regenerate metadata, never
        # mutate their assets, notes, tags or original signed feeds.
        release = json.loads(gh('api',f'repos/{CURRENT}/releases/latest'))
        current,legacy,current_oterm,legacy_oterm = prepare_existing(release,args.tag,public,key)
    if args.release_output:
        root = args.release_output
        migration_release = dict(tag_name=args.tag, draft=False, prerelease=False,
            body=(root/'RELEASE_NOTES.md').read_text(), assets=[dict(name=p.name, size=p.stat().st_size, state='uploaded',
            browser_download_url=f'https://github.com/{CURRENT}/releases/download/{args.tag}/{p.name}') for p in root.glob('*.dmg')])
    else:
        migration_release = release
    if M.marker(CURRENT) not in migration_release['body']:
        migration_release = json.loads(gh('api',f'repos/{CURRENT}/releases/tags/v{M.VERSION}'))
    frozen_current = M.document(migration_release, CURRENT, public, PAGES)
    frozen_legacy = M.document(migration_release, LEGACY, public, PAGES)
    PAGES.write_site(current,args.output/'current',frozen_current,oterm=current_oterm)
    PAGES.write_site(legacy,args.output/'legacy',frozen_legacy,oterm=legacy_oterm)
    print('Prepared signed current and legacy update sites for',args.tag,'; no installer compilation performed.')


if __name__ == '__main__': main()
