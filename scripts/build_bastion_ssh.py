#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Build the askpass-aware OpenSSH client from verified local source archives."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
from compilation_cache import CompilationCache, bastion_ssh_inputs, toolchain_identity

ROOT = Path(__file__).resolve().parents[1]
ARCHIVES = {
    "libressl-4.4.1": "290cdf1b53c086255dc302f118b98602a444e9ae6d11e9bfdd8c9b1b60aa3a22",
    "openssh-10.6p2": "9ae44872090cf2f06b3cf9ff147e7f16f309671340763ed2f99248398ae29d5b",
}
CACHED_OUTPUTS = ['OShell-SSH', 'OpenSSH-LICENSE.txt', 'LibreSSL-LICENSE.txt']


def _install_outputs(source, contents):
    helpers = contents / 'Helpers'
    resources = contents / 'Resources'
    helpers.mkdir(parents=True, exist_ok=True)
    resources.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source / 'OShell-SSH', helpers / 'OShell-SSH')
    for name in ('OpenSSH-LICENSE.txt', 'LibreSSL-LICENSE.txt'):
        shutil.copy2(source / name, resources / name)


def verified_archive_digests(root=ROOT, archives=ARCHIVES):
    actual = {}
    for name, expected in sorted(archives.items()):
        archive = root / 'Vendor' / (name + '.tar.gz')
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        if digest != expected:
            raise ValueError(f'Unexpected source checksum for {name}')
        actual[name] = digest
    return actual


def local_recipe_fingerprint(root, arch, minimum, archive_digests, patch, script_path=Path(__file__)):
    return hashlib.sha256(
        patch.read_bytes()
        + script_path.read_bytes()
        + json.dumps(
            dict(arch=arch, minimum=minimum, archives=archive_digests, toolchain=toolchain_identity()),
            sort_keys=True,
        ).encode()
    ).hexdigest()


def build(work, arch, minimum, contents):
    work = work.resolve()
    base = work / f'bastion-ssh-{arch}-{minimum}'
    cache = CompilationCache(
        ROOT,
        f'bastion-ssh-{arch}-{minimum}',
        bastion_ssh_inputs(),
        dict(arch=arch, minimum=minimum),
        cache_env='OSHELL_SSH_CACHE_DIR',
        fallback_env='OSHELL_COMPILATION_CACHE_DIR',
    )
    restored = work / f'cached-bastion-ssh-{arch}-{minimum}'
    if restored.exists():
        shutil.rmtree(restored)
    if cache.restore(restored, CACHED_OUTPUTS):
        _install_outputs(restored, contents)
        return

    base.mkdir(parents=True, exist_ok=True)
    flags = f'-Os -arch {arch} -mmacosx-version-min={minimum} -ffile-prefix-map={base}=/OShell'
    env = dict(os.environ, PATH='/usr/bin:/bin:/usr/sbin:/sbin', CC='clang', CFLAGS=flags,
               LDFLAGS=f'-arch {arch} -mmacosx-version-min={minimum}')
    crypto, ssh = (base / name for name in ARCHIVES)
    patch = ROOT / 'Vendor/openssh-bastion-askpass.patch'
    # 在检查本地 .recipe 之前先核验所有源码归档摘要，并将其纳入本地指纹，
    # 避免保留 work 目录时源码包变化却复用旧二进制并污染外层缓存键。
    archive_digests = verified_archive_digests(ROOT, ARCHIVES)
    fingerprint = local_recipe_fingerprint(ROOT, arch, minimum, archive_digests, patch)
    stamp = base / '.recipe'
    if not stamp.exists() or stamp.read_text() != fingerprint or not (ssh / 'ssh').is_file():
        for name in ARCHIVES:
            archive = ROOT / 'Vendor' / (name + '.tar.gz')
            if (base / name).exists():
                shutil.rmtree(base / name)
            subprocess.run(['tar', '-xzf', archive, '-C', base], check=True)
        def run(cwd, *args):
            subprocess.run(args, cwd=cwd, env=env, check=True)
        host = ('aarch64' if arch == 'arm64' else arch) + '-apple-darwin'
        run(crypto, './configure', '--prefix=/usr', '--disable-shared', '--disable-tests', '--enable-static', '--host=' + host)
        run(crypto, 'make', '-C', 'crypto', '-j8')
        run(ssh, 'patch', '-p1', '-i', patch)
        env.update(CPPFLAGS=f'-I{crypto}/include', LIBS='-framework GSS', PKGCONFIG='no')
        env['LDFLAGS'] += f' -L{crypto}/crypto/.libs'
        run(ssh, './configure', '--prefix=/usr', '--sysconfdir=/etc/ssh', '--libexecdir=/usr/libexec',
            '--with-kerberos5=/usr', '--host=' + host)
        run(ssh, 'make', '-j8', 'ssh')
        stamp.write_text(fingerprint)
    staged = base / '.staged-cache-outputs'
    if staged.exists():
        shutil.rmtree(staged)
    staged.mkdir(parents=True, exist_ok=True)
    shutil.copy2(ssh / 'ssh', staged / 'OShell-SSH')
    shutil.copy2(ssh / 'LICENCE', staged / 'OpenSSH-LICENSE.txt')
    shutil.copy2(crypto / 'COPYING', staged / 'LibreSSL-LICENSE.txt')
    cache.store(staged, CACHED_OUTPUTS)
    _install_outputs(staged, contents)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('work', type=Path)
    parser.add_argument('arch', choices=['arm64', 'x86_64'])
    parser.add_argument('minimum')
    parser.add_argument('contents', type=Path)
    args = parser.parse_args()
    build(args.work, args.arch, args.minimum, args.contents)
