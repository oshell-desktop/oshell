#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Exercises the actual bundled SDK STDIO server against a disposable OShell test window.
No model provider or real SSH credentials are used. Run through run-ui-tests.py agent-control.
"""
import argparse, base64, json, os, select, shlex, subprocess, time, uuid
from pathlib import Path

parser = argparse.ArgumentParser(); parser.add_argument('--fixture', type=Path, required=True)
root = parser.parse_args().fixture
config = json.loads((root/'fixture.json').read_text())
checks = {}

def check(name, value):
    checks[name] = bool(value)
    if not value: raise AssertionError(name)

def action(name, **extra):
    request = dict(id=str(uuid.uuid4()), action=name, **extra)
    temp = root/'action.tmp'; temp.write_text(json.dumps(request)); temp.replace(root/'action.json')
    limit = time.monotonic()+10
    while time.monotonic()<limit:
        if (root/'ack').exists():
            reply = (root/'ack').read_text()
            if reply == request['id']: return
            if reply.startswith('error:'): raise RuntimeError(reply)
        time.sleep(.03)
    raise TimeoutError(name)

class Client:
    def __init__(self, token=None, name='Codex', version='2025-11-25'):
        env = dict(os.environ, OSHELL_AGENT_SOCKET=config['socket'], OSHELL_AGENT_TOKEN=token or config['token'])
        self.process = subprocess.Popen([config['helper']], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=env, bufsize=0)
        self.counter=0; self.buffer=b''; self.responses={}
        response=self.rpc('initialize',dict(protocolVersion=version, capabilities={'experimental':{'fixture':{'enabled':True}}}, clientInfo=dict(name=name,version='fixture')))
        check(name+'Negotiation', response.get('result',{}).get('protocolVersion') in ['2024-11-05','2025-03-26','2025-06-18','2025-11-25'])
        self.send(dict(jsonrpc='2.0',method='notifications/initialized'))
    def send(self, message):
        self.process.stdin.write(json.dumps(message).encode()+b'\n'); self.process.stdin.flush()
    def rpc(self, method, params):
        self.counter+=1; number=self.counter
        self.send(dict(jsonrpc='2.0',id=number,method=method,params=params))
        return self.response(number)
    def response(self, number):
        if number in self.responses:return self.responses.pop(number)
        deadline=time.monotonic()+15
        while time.monotonic()<deadline:
            if b'\n' not in self.buffer:
                ready,_,_=select.select([self.process.stdout],[],[],max(0,deadline-time.monotonic()))
                if not ready: break
                chunk=os.read(self.process.stdout.fileno(),65536)
                if not chunk: raise RuntimeError('MCP helper exited')
                self.buffer+=chunk; continue
            line,self.buffer=self.buffer.split(b'\n',1)
            message=json.loads(line)
            if message.get('id')==number: return message
            if 'id' in message:self.responses[message['id']]=message
        raise TimeoutError('response')
    def tool(self,name,**arguments):
        reply=self.rpc('tools/call',dict(name=name,arguments=arguments))
        if 'error' in reply: return {'error':reply['error']}
        result=reply['result']; text=result['content'][0]['text']
        if result.get('isError'): return {'error':text}
        return json.loads(text)
    def close(self):
        self.process.stdin.close()
        try:self.process.wait(3)
        except subprocess.TimeoutExpired:self.process.terminate();self.process.wait(3)

def output(result):
    return result['output_text'].encode() if result['encoding'] == 'utf8' else base64.b64decode(result['output_base64'])

def exec_call(c, command, **arguments):
    return c.tool('session_exec', command=command, approval_wait_ms=0, **arguments)

def pending(c, command):
    result = exec_call(c, command)
    check('pendingApprovalHasID', result.get('state') == 'pending_approval' and result['next_action'] == 'approve_in_oshell')
    return result['operation_id']

def state(c, screen=False):
    return c.tool('session_read', session_id=config['pane'], include_screen=screen)

def run(c):
    catalog = c.rpc('tools/list', {})['result']['tools']
    check('fourTools', {item['name'] for item in catalog} == {'sessions_list','session_exec','session_read','session_stop'})
    listing = c.tool('sessions_list')['sessions']
    check('scopedTopology', len(listing) == 1 and listing[0]['session_id'] == config['pane'] and listing[0]['group_title'] and listing[0]['can_exec'])
    check('hiddenPaneDenied', 'error' in c.tool('session_read', session_id=config['hidden']))
    bad = Client(token='invalid-fixture-token')
    try: check('pairingRequired', 'error' in bad.tool('sessions_list'))
    finally: bad.close()
    check('noScreenOnMetadataRead', 'screen' not in state(c))
    first = exec_call(c,'pwd')
    check('lazyShellAndDefaultText', first.get('completed') and first['view']=='text' and first['output_text'].startswith('/'))
    check('dangerDenied', 'error' in exec_call(c,'rm -rf /'))
    check('interactiveGuidance', 'cat/head/tail' in exec_call(c,'less file').get('error',''))
    action('human',value="printf 'manual-idle-ok\\n'\r")
    time.sleep(.2)
    check('manualInputWhileIdle', 'manual-idle-ok' in state(c, True)['screen'] and exec_call(c,'pwd').get('completed'))

    op = pending(c,"printf '中文\\n'\nprintf 'second line\\n'")
    action('approve',operation=op)
    result = c.tool('session_read', operation_id=op)
    check('approvedMultilineOutput', result['completed'] and result['output_text']=='中文\nsecond line\n')
    op = pending(c,"printf 'cancelled'")
    check('stopBeforeSend', c.tool('session_stop',operation_id=op)['state']=='cancelled_before_send')
    c.counter += 1
    request = c.counter
    c.send(dict(jsonrpc='2.0',id=request,method='tools/call',params=dict(name='session_exec',arguments=dict(command="printf 'transparent-result'"))))
    deadline = time.monotonic() + 5
    while time.monotonic() < deadline:
        waiting = state(c)['current_operation']
        if waiting and waiting['state'] == 'pending_approval':
            action('approve', operation=waiting['operation_id'])
            break
        time.sleep(.03)
    completed = json.loads(c.response(request)['result']['content'][0]['text'])
    check('transparentApprovalAndCompletion', completed['completed'] and completed['output_text']=='transparent-result')
    op = pending(c,"printf 'denied'")
    action('deny',operation=op)
    check('inlineDenial', c.tool('session_read',operation_id=op)['state']=='denied')
    op = pending(c,"printf 'stale'")
    action('permission',value='ask')
    check('permissionInvalidatesApproval', c.tool('session_read',operation_id=op)['state']=='cancelled_before_send')
    action('permission',value='assist')
    op = pending(c, "sleep 20")
    action('approve',operation=op)
    time.sleep(.2)
    action('human',value='BLOCKED_KEY_FIXTURE')
    check('runningLease', 'BLOCKED_KEY_FIXTURE' not in state(c, True)['screen'])
    action('ctrl_c')
    check('ctrlCPausesOnlyThisSession', state(c)['state']=='paused' and len(c.tool('sessions_list')['sessions'])==1)
    time.sleep(.25)
    action('integrate')
    check('manualResume', exec_call(c,'pwd').get('completed'))
    op = pending(c, "bash -c " + shlex.quote("IFS= read -rs -p 'Password: ' answer; printf '\\n'"))
    action('approve', operation=op)
    deadline = time.monotonic() + 5
    while time.monotonic() < deadline and state(c)['state'] != 'paused':
        time.sleep(.03)
    guarded = state(c, True)
    check('authenticationPromptProtectsScreen', guarded['state'] == 'paused' and 'screen' not in guarded)
    for chunk in ['fixture-direct-', 'typed-secret', '\r']:
        action('human', value=chunk)
    action('waitForPrompt')
    action('human', value="printf 'manual-after-auth\\n'\r")
    action('waitForPrompt')
    action('resumeInline')
    check('manualAuthenticationResumes', exec_call(c, 'pwd').get('completed'))
    op = pending(c, "sleep 1")
    action('approve', operation=op)
    time.sleep(.15)
    action('escape')
    check('doubleEscapePausesThisPane', state(c)['state'] == 'paused')
    time.sleep(1)
    action('integrate')
    action('reuse')
    check('regrantExecutesAgainstSamePane', exec_call(c,'pwd').get('completed'))
    if not config['ssh']:
        op = pending(c,'pytest --version')
        action('allowPrefix',operation=op)
        c.tool('session_read',operation_id=op)
        check('sessionAllowlistApplies', exec_call(c,'pytest --version').get('completed'))
    action('permission',value='full')
    file_command = 'touch TEST_MCP_SCOPE_FILE'
    if config['ssh']:
        op = pending(c,file_command)
        action('deny',operation=op)
        op = pending(c,"python3 -c 'print(1)'")
        action('deny',operation=op)
        check('remoteFullQuery', exec_call(c,'pwd')['completed'])
    else:
        check('localFullDevelopment', exec_call(c,"printf 'local-full\\n' | cat")['output_text']=='local-full\n')
    action('permission',value='assist')
    if os.environ.get('OSHELL_AGENT_REAL_CLIENTS') == '1':
        import importlib.util
        spec=importlib.util.spec_from_file_location('agent_clients',Path(__file__).with_name('test-agent-clients.py'))
        module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
        checks.update(module.run_clients(root,config,action))
    action('all')
    check('multipleTargetsRequireID', all(s['session_id'] in exec_call(c,'pwd').get('error','') for s in c.tool('sessions_list')['sessions']))
    before = {s['session_id'] for s in c.tool('sessions_list')['sessions']}
    action('addPane')
    deadline = time.monotonic() + 5
    while time.monotonic() < deadline:
        after = {s['session_id'] for s in c.tool('sessions_list')['sessions']}
        if after > before: break
        time.sleep(.05)
    check('newPaneDynamicallyAuthorized', before < after)
    action('generation')
    check('reconnectedPaneVisibleWithoutRegrant', state(c)['state'] == 'idle' and 'screen' in state(c, True))
    action('sensitive')
    time.sleep(.2)
    check('sensitiveScreenOmitted', 'screen' not in state(c, True))
    action('audit_fail')
    time.sleep(.15)
    check('failedAuditPausesAutomation', state(c)['state']=='paused')
    action('human',value='\x15')

if __name__ == '__main__':
    client = Client()
    try: run(client)
    finally:
        client.close()
        (root/'checks.json').write_text(json.dumps(checks,ensure_ascii=False,indent=2))
    print('PASS',len(checks),'MCP checks')
