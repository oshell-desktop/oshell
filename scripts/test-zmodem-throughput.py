#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Real production Swift bridge + lrz over a raw PTY, with ordered RTT emulation.

No UI, SSH accounts or user data. Compile current sources once; the baseline
changes only the helper's window back to 16 KiB. Temporary outputs self-delete.
"""
import argparse
from collections import deque
import errno
import hashlib
import json
import os
from pathlib import Path
import select
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
import tty

ROOT = Path(__file__).resolve().parent.parent


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run_case(binary, helpers, root, name, files, *, delay=0, baseline=False,
             cancel=False, destination=None, plain_receiver=False, corrupt=False, progress_ui=False, download=False):
    work = root/name
    work.mkdir()
    destination = destination or work/'received'
    destination.mkdir(exist_ok=True)
    result_path = work/'result.json'
    env = dict(os.environ, OSHELL_HELPERS=str(helpers), OSHELL_DATA_DIR=str(work/'config'),
               OSHELL_FIXTURE_ARGS=str(work/'args.json'),
               OSHELL_FIXTURE_CANCEL='1' if cancel else '0',
               OSHELL_FIXTURE_BASELINE='1' if baseline else '0',
               OSHELL_FIXTURE_PROGRESS_UI='1' if progress_ui else '0', OSHELL_ZMODEM_TRACE='0',
               OSHELL_FIXTURE_DOWNLOAD_DIRECTORY=str(destination) if download else '',
               OSHELL_FIXTURE_LINGER='1' if download else '0')
    master, slave = os.openpty()
    tty.setraw(slave)
    processes = []
    started = time.monotonic()
    max_pending = 0
    sent_bytes = 0
    corrupted = False
    try:
        with (work/'receiver.log').open('wb') as receive_log, (work/'sender.log').open('wb') as send_log:
            receive_args = [] if plain_receiver else ['-b', '-e', '-E', '--junk-path']
            peer_args = ([str(helpers/'peer-lsz'), '-b', '-e', '-w', '131072', '--', *map(str, files)]
                         if download else [str(helpers/'lrz'), *receive_args])
            peer = subprocess.Popen(peer_args,
                                    stdin=slave, stdout=slave, stderr=receive_log, cwd=destination)
            processes.append(peer)
            os.close(slave)
            slave = -1
            client = subprocess.Popen([str(binary), str(result_path), *map(str, files)],
                                      stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=send_log,
                                      env=env, start_new_session=True)
            processes.append(client)
            inbound, outbound = client.stdin.fileno(), client.stdout.fileno()
            for fd in (master, inbound, outbound):
                os.set_blocking(fd, False)
            readers = {outbound: master, master: inbound}
            pending = {master: deque(), inbound: deque()}
            sizes = {master: 0, inbound: 0}
            while client.poll() is None or (not cancel and (peer.poll() is None or sizes[master])):
                assert time.monotonic()-started < 65, name+' timed out'
                now = time.monotonic()
                writable = [fd for fd, queue in pending.items() if queue and queue[0][0] <= now]
                deadlines = [queue[0][0] for queue in pending.values() if queue]
                timeout = max(0, min(.01, min(deadlines)-now)) if deadlines else .01
                readable = [fd for fd, target in readers.items() if sizes[target] < 4*1024*1024]
                ready, writes, _ = select.select(readable, writable, [], timeout)
                for fd in ready:
                    try:
                        data = os.read(fd, 8192)
                    except BlockingIOError:
                        continue
                    except OSError as error:
                        if error.errno != errno.EIO:
                            raise
                        data = b''
                    target = readers[fd]
                    if not data:
                        del readers[fd]
                        continue
                    if fd == outbound:
                        sent_bytes += len(data)
                        if corrupt and not corrupted and sent_bytes > 8192:
                            # Alter one printable byte inside a data frame, away
                            # from startup headers. The real peer must request
                            # retransmission; a successful hash alone is not enough
                            # unless this mutation was actually injected.
                            index = next((i for i, byte in enumerate(data) if 0x40 <= byte <= 0x7D), None)
                            if index is not None:
                                data = data[:index]+bytes([data[index] ^ 1])+data[index+1:]
                                corrupted = True
                    pending[target].append((time.monotonic()+delay, memoryview(data)))
                    sizes[target] += len(data)
                    max_pending = max(max_pending, sum(sizes.values()))
                for fd in writes:
                    due, data = pending[fd][0]
                    try:
                        count = os.write(fd, data)
                    except BlockingIOError:
                        continue
                    except (BrokenPipeError, OSError):
                        if client.poll() is None:
                            raise
                        pending[fd].clear()
                        sizes[fd] = 0
                        continue
                    sizes[fd] -= count
                    if count == len(data):
                        pending[fd].popleft()
                    else:
                        pending[fd][0] = (due, data[count:])
            elapsed = time.monotonic()-started
            assert client.wait(timeout=5) == 0, (name, (work/'sender.log').read_text())
            result = json.loads(result_path.read_text())
            assert result['endCount'] == 1 and result['lateProgress'] == 0, result
            if not cancel:
                assert peer.wait(timeout=5) == 0, (name, (work/'receiver.log').read_text())
                assert result['status'] == 0
                for source in files:
                    received = destination/source.name
                    if name == 'collision':
                        received = received.with_name(received.name+'.0')
                    assert received.exists() and digest(source) == digest(received), (name, source.name)
                assert not corrupt or corrupted, 'Fault injection never reached a data frame'
            else:
                assert result['status'] != 0 and result['cancelScheduled'], result
                assert elapsed < 5, 'Cancellation must not wait for the expanded window to drain'
            if not download:
                invocation = json.loads((work/'args.json').read_text())
                args = invocation['arguments']
                assert args[args.index('-w')+1] == '131072', args
                assert '-e' in args and '--' in args and not {'-8', '--try-8k'} & set(args)
                try:
                    os.kill(invocation['pid'], 0)
                except ProcessLookupError:
                    pass
                else:
                    raise AssertionError('Transfer helper did not exit')
            total = sum(file.stat().st_size for file in files)
            summary = dict(name=name, seconds=round(elapsed, 4), rttMs=delay*2000,
                           window=16384 if baseline else 131072, payloadBytes=total,
                           mibPerSecond=None if cancel else round(total/elapsed/1024/1024, 3),
                           maxRelayPendingBytes=max_pending, cancelled=cancel,
                           corruptionInjected=corrupted,
                           sha256Match=None if cancel else True,
                           progressCallbacks=result['progressCallbacks'],
                           progressSeconds=round(result['progressSeconds'], 5),
                           cpuSeconds=round(result['cpuSeconds'], 5),
                           direction='download' if download else 'upload', lateProgress=result['lateProgress'])
            print(json.dumps(summary), flush=True)
            return summary
    except BaseException:
        for label in ('receiver', 'sender'):
            path = work/(label+'.log')
            if path.exists():
                print(name+' '+label+': '+path.read_text(errors='replace')[-4096:], file=sys.stderr, flush=True)
        raise
    finally:
        for process in reversed(processes):
            if process.poll() is None:
                process.terminate()
            try:
                process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
            for stream in (process.stdin, process.stdout):
                if stream:
                    stream.close()
        os.close(master)
        if slave >= 0:
            os.close(slave)


def progress_lifecycle(binary, root):
    helpers = root/'progress-helpers'
    helpers.mkdir()
    # Deliberately diagnostic-only helper: exercise the actual stderr parser,
    # coalescing timer and process/EOF completion with controlled lifecycle order.
    helper = helpers/'lsz'
    helper.write_text('#!'+sys.executable+'\n'+'''
import os,sys,time
mode=os.environ['OSHELL_FIXTURE_PROGRESS_MODE']
os.write(2,b'Sending: fixture.bin\\r')
for count in range(101):
    os.write(2,('Bytes Sent: %d/100 BPS: 1024\\r'%count).encode())
    if mode=='failure' and count==25: break
    time.sleep(.005)
if mode=='batch':
    os.write(2,'Sending: 空文件.bin\\rBytes Sent: 0/0 BPS: 0\\r'.encode())
time.sleep(.03)
if mode=='late-stderr' and os.fork()==0:
    os.close(0);os.close(1)
    time.sleep(.5)
    os.write(2,b'Sending: stale.bin\\rBytes Sent: 1/10 BPS: 1\\r')
    os._exit(0)
sys.exit(1 if mode=='failure' else 0)
''')
    helper.chmod(0o700)
    results = []
    for mode in ('normal', 'batch', 'failure', 'late-stderr'):
        output = root/('progress-'+mode+'.json')
        env = dict(os.environ, OSHELL_HELPERS=str(helpers), OSHELL_DATA_DIR=str(root/'progress-config'),
                   OSHELL_FIXTURE_PROGRESS_MODE=mode, OSHELL_FIXTURE_LINGER='1',
                   OSHELL_FIXTURE_CANCEL='0', OSHELL_FIXTURE_PROGRESS_UI='1',
                   OSHELL_FIXTURE_DOWNLOAD_DIRECTORY='', OSHELL_ZMODEM_TRACE='0')
        run = subprocess.run([str(binary), str(output)], input=b'', capture_output=True, env=env, timeout=5)
        result = json.loads(output.read_text())
        assert run.returncode == (1 if mode=='failure' else 0), (mode, run.stderr)
        assert result['endCount'] == 1 and result['lateProgress'] == 0, (mode, result)
        assert result['progressCallbacks'] <= result['completionSeconds']*10+3, (mode, result)
        assert result['lastFilename'] == ('空文件.bin' if mode=='batch' else 'fixture.bin'), result
        assert result['lastBytes'] == (25 if mode=='failure' else 0 if mode=='batch' else 100), result
        assert result['lastTotal'] == (0 if mode=='batch' else 100), result
        if mode=='late-stderr':
            assert result['completionSeconds'] < .95, 'Completion waited for inherited stderr'
        results.append(dict(name=mode, passed=True, **result))
    print('Progress lifecycle: '+json.dumps(results, ensure_ascii=False), flush=True)
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--helpers', type=Path, default=ROOT/'dist/OShell.app/Contents/Helpers')
    parser.add_argument('--output', type=Path, default=ROOT/'validation/zmodem-throughput.json')
    parser.add_argument('--recovery-only', action='store_true', help='only plain rz and damaged-frame recovery')
    parser.add_argument('--lifecycle-only', action='store_true', help='only download and progress completion/cancellation checks')
    parser.add_argument('--baseline-source', type=Path, help='also compare a prior Transfer.swift at the same window using the real progress view, without windows')
    args = parser.parse_args()
    for helper in ('lrz', 'lsz'):
        assert (args.helpers/helper).is_file(), 'Pass --helpers with built lrz/lsz executables'
    with tempfile.TemporaryDirectory(prefix='oshell-zmodem-throughput-', dir='/tmp') as temporary:
        root = Path(temporary)
        swift = ['swiftc', '-swift-version', '5', '-O', '-whole-module-optimization',
                 '-module-cache-path', str(root/'modules')]
        print('Compiling actual OShellCore and ZmodemTransfer (no application launch)', flush=True)
        subprocess.run(swift + ['-emit-library', '-emit-module', '-module-name', 'OShellCore',
                               *map(str, sorted((ROOT/'Sources/OShellCore').glob('*.swift'))),
                               '-o', str(root/'libOShellCore.dylib'),
                               '-emit-module-path', str(root/'OShellCore.swiftmodule')], check=True)
        shutil.copyfile(ROOT/'scripts/fixtures/zmodem-throughput.swift', root/'main.swift')
        binary = root/'transfer-check'
        def compile_bridge(source, output):
            subprocess.run(swift + ['-I', str(root), '-L', str(root), '-lOShellCore',
                                   '-Xlinker', '-rpath', '-Xlinker', str(root), str(source),
                                   str(ROOT/'Sources/OShell/TransferDiagnostics.swift'),
                                   str(ROOT/'Sources/OShell/ZmodemProgressView.swift'),
                                   str(root/'main.swift'), '-o', str(output)], check=True)
        compile_bridge(ROOT/'Sources/OShell/Transfer.swift', binary)
        if args.baseline_source:
            compile_bridge(args.baseline_source, root/'baseline-check')
        helpers = root/'helpers'
        helpers.mkdir()
        (helpers/'lrz').symlink_to(args.helpers.resolve()/'lrz')
        (helpers/'peer-lsz').symlink_to(args.helpers.resolve()/'lsz')
        wrapper = helpers/'lsz'
        wrapper.write_text('#!'+sys.executable+'\n'+
                           'import json,os,sys\n'
                           'from pathlib import Path\n'
                           'args=sys.argv[1:]\n'
                           'Path(os.environ["OSHELL_FIXTURE_ARGS"]).write_text(json.dumps({"arguments":args,"pid":os.getpid()}))\n'
                           'if os.environ["OSHELL_FIXTURE_BASELINE"]=="1": args[args.index("-w")+1]="16384"\n'
                           'os.execv('+repr(str(args.helpers.resolve()/'lsz'))+', ["lsz",*args])\n')
        wrapper.chmod(0o700)
        source = root/'source'
        source.mkdir()
        payload = source/'binary.bin'
        payload.write_bytes(bytes(range(256))*16384)
        results = []
        speedup = None
        if not args.recovery_only and not args.lifecycle_only:
            for delay in (0, .02):
                for baseline in (True, False):
                    name = ('baseline' if baseline else 'optimized')+('-rtt40' if delay else '-local')
                    results.append(run_case(binary, helpers, root, name, [payload], delay=delay, baseline=baseline))
            speedup = round(results[2]['seconds']/results[3]['seconds'], 2)
            assert speedup >= 3, f'40 ms RTT throughput regression: {speedup:.2f}x'
            batch = [source/'empty', source/'中文 空格.bin', source/'.hidden']
            for path, data in zip(batch, (b'', bytes(range(256))*257, b'\0\x11\x13\x18\xff')):
                path.write_bytes(data)
            destination = root/'batch-destination'
            for name in ('batch', 'collision'):
                results.append(run_case(binary, helpers, root, name, batch, delay=.005, destination=destination))
            # Worst-case escaping expands each payload byte; exercise more than one window.
            escaped = source/'all-controls.bin'
            escaped.write_bytes(b'\x18'*(2*1024*1024))
            results.append(run_case(binary, helpers, root, 'escaped', [escaped], delay=.02))
            results.append(run_case(binary, helpers, root, 'cancel', [payload], delay=.02, cancel=True))
        if not args.lifecycle_only:
            results.append(run_case(binary, helpers, root, 'plain-rz', [payload], delay=.02, plain_receiver=True))
            results.append(run_case(binary, helpers, root, 'crc-recovery', [payload], delay=.02, corrupt=True))
            escaped = source/'all-controls.bin'
            escaped.write_bytes(b'\x18'*(2*1024*1024))
            results.append(run_case(binary, helpers, root, 'escaped-crc-recovery', [escaped], delay=.02, corrupt=True))
        lifecycle = None
        if not args.recovery_only:
            results.append(run_case(binary, helpers, root, 'download', [payload], delay=.02, download=True))
            results.append(run_case(binary, helpers, root, 'download-cancel', [payload], delay=.02, download=True, cancel=True))
            lifecycle = progress_lifecycle(binary, root)
        comparison = None
        if args.baseline_source:
            large = source/'ui-throughput.bin'
            large.write_bytes(bytes(range(256))*65536)
            before, after = [], []
            for iteration in range(3):
                before.append(run_case(root/'baseline-check', helpers, root, f'ui-before-{iteration}', [large], progress_ui=True))
                after.append(run_case(binary, helpers, root, f'ui-after-{iteration}', [large], progress_ui=True))
                assert after[-1]['progressCallbacks'] <= after[-1]['seconds']*10+3, after[-1]
            comparison = dict(baselineSourceSHA256=digest(args.baseline_source), payloadBytes=large.stat().st_size,
                              before=before, after=after,
                              medianSpeedup=round(statistics.median(c['seconds'] for c in before)/statistics.median(c['seconds'] for c in after), 2),
                              callbackReduction=round(1-sum(c['progressCallbacks'] for c in after)/sum(c['progressCallbacks'] for c in before), 4))
            assert comparison['callbackReduction'] > .9, comparison
            print('Progress UI comparison: '+json.dumps(comparison), flush=True)
        report = dict(passed=True, speedupAt40msRTT=speedup, cases=results,
                      progressComparison=comparison,
                      progressLifecycle=lifecycle,
                      transport='Production Swift bridge, raw PTY, ordered latency relay, real lrz/lsz; no SSH encryption or SFTP benchmark',
                      sourceSHA256=digest(ROOT/'Sources/OShell/Transfer.swift'))
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, ensure_ascii=False, indent=2)+'\n')
        print(f'PASS: {len(results)} transfers'+(f'; {speedup:.2f}x throughput at 40 ms RTT' if speedup else ''), flush=True)


if __name__ == '__main__':
    main()
