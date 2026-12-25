# SPDX-License-Identifier: GPL-3.0-only
"""Compilation recipes only; packaging, version and signing changes do not invalidate them."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
from compilation_cache import CompilationCache, swift_source_inputs, swift_configuration_inputs
from incremental_cache import IncrementalCache, affected_products

PROGRAMS = {'OShell':'MacOS/OShell', 'OShell-ZOC':'MacOS/OShell-ZOC',
    'OShell-FileZilla':'Helpers/OShell-FileZilla.app/Contents/MacOS/OShell-FileZilla',
    'OShell-MCP':'Helpers/OShell-MCP', 'OShellAskpass':'Helpers/OShellAskpass', 'OShellProxy':'Helpers/OShellProxy'}

def build_swift(root, logs, run, flavor, arch, minimum, tests=False):
    base = root / f'work/build-{flavor}'
    if tests: base = root / f'work/build-test-{flavor}-{arch}'
    variant = dict(flavor=flavor, arch=arch, minimum=minimum, tests=tests)
    sources = swift_source_inputs(root, tests=tests)
    configuration = swift_configuration_inputs()
    cache = CompilationCache(root, f'swift-{flavor}-{arch}-{minimum}', sources, variant)
    restored = base/'cached-products'
    if restored.exists(): shutil.rmtree(restored)
    products = [*PROGRAMS, 'oTerm', 'OShellCoreChecks']
    if cache.restore(restored, products): return restored
    env = dict(os.environ, OSHELL_TEST_HARNESS='1' if tests else '0')
    modules_dir = base/'modules'
    env.setdefault('CLANG_MODULE_CACHE_PATH', str(modules_dir))
    env.setdefault('SWIFTPM_MODULECACHE_OVERRIDE', str(modules_dir))
    args = ['swift','build','--package-path',root,'--scratch-path',base/'swift','--cache-path',base/'cache',
        '--config-path',base/'config','--security-path',base/'security','--disable-sandbox','-c','release',
        '--triple',f'{arch}-apple-macosx{minimum}', '-Xlinker','-rpath','-Xlinker','@executable_path/../Frameworks',
        '-Xlinker','-rpath','-Xlinker','@executable_path/../../../../Frameworks']
    args += ['-Xswiftc','-file-prefix-map','-Xswiftc',f'{root}=/OShell','-Xswiftc','-debug-prefix-map','-Xswiftc',f'{root}=/OShell','-Xswiftc','-file-compilation-dir','-Xswiftc','/OShell','-Xcc',f'-ffile-prefix-map={root}=/OShell']
    print('Building',flavor,arch,flush=True)
    incremental = IncrementalCache(root, f'{flavor}-{arch}-{minimum}',
        configuration, sources, variant)
    with incremental.workspace(base):
        selected = None
        if incremental.restored:
            def describe_package(package_path, scratch_root):
                cmd = ['swift', 'package', '--package-path', package_path, '--scratch-path', scratch_root/'swift',
                       '--cache-path', scratch_root/'cache', '--config-path', scratch_root/'config',
                       '--security-path', scratch_root/'security', '--disable-sandbox', 'describe', '--type', 'json']
                return json.loads(subprocess.check_output(list(map(str, cmd)), env=env, text=True))
            try:
                graph = describe_package(root, base)
                dependency_graphs = {}
                with tempfile.TemporaryDirectory(prefix='oshell-dep-describe-') as dep_tmp:
                    dep_scratch = Path(dep_tmp)
                    for idx, dep in enumerate(graph.get('dependencies', [])):
                        if isinstance(dep, dict) and dep.get('type') == 'fileSystem' and isinstance(dep.get('path'), str):
                            dep_path = Path(dep['path']).resolve()
                            if dep_path.is_relative_to(root.resolve()) and (dep_path/'Package.swift').is_file():
                                dependency_graphs[dep_path] = describe_package(dep_path, dep_scratch/f'dep-{idx}')
                selected = affected_products(root, incremental.changed_inputs, graph, set(products), dependency_graphs=dependency_graphs)
            except (ValueError, OSError, subprocess.CalledProcessError):
                # Rebuilding the full graph is safe when product selection is unavailable.
                pass
        log = f'package-{flavor}-{arch}-build.log'
        if selected is None:
            run(args,env=env,log=log)
        else:
            print('SwiftPM affected products:', ', '.join(selected) or 'none', flush=True)
            with (logs/log).open('wb') as stream:
                if not selected:
                    stream.write(b'No compiled inputs changed; restored products are current.\n')
                for product in selected:
                    subprocess.run(list(map(str, [*args, '--product', product])), cwd=root, env=env,
                                   stdout=stream, stderr=subprocess.STDOUT, check=True)
    # SwiftBuild and older SwiftPM use different product directories. Never
    # guess: a previous toolchain may have left valid but stale binaries there.
    binaries = Path(subprocess.check_output(list(map(str, [*args, '--show-bin-path'])), cwd=root, env=env, text=True).strip())
    cache.store(binaries, products + [p.name for p in binaries.glob('*.bundle')])
    return binaries

