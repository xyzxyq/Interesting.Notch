#!/usr/bin/env python3
"""Exercise the native executable against a fake Codex router, never real user tasks."""
from http.client import HTTPConnection
import json
import os
from pathlib import Path
import queue
import plistlib
import runpy
import socket
import sqlite3
import struct
import subprocess
import sys
import tempfile
import threading
import time
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[1]
TASK = '11111111-1111-4111-8111-111111111111'


def frame(value):
    body = json.dumps(value).encode()
    return struct.pack('<I', len(body)) + body


def receive(peer):
    def exact(count):
        data = b''
        while len(data) < count:
            part = peer.recv(count - len(data))
            if not part:
                raise EOFError()
            data += part
        return data
    length = struct.unpack('<I', exact(4))[0]
    return json.loads(exact(length))


def check_installer(binary):
    # Only the filesystem is real here; never load/unload the user's LaunchAgent.
    original_run = subprocess.run
    original_popen = subprocess.Popen
    with tempfile.TemporaryDirectory(prefix='notch-install-') as directory:
        home = Path(directory)
        plist = home / 'Library/LaunchAgents/local.interestingnotch.codex-bridge.plist'
        plist.parent.mkdir(parents=True)
        previous = plistlib.dumps(dict(Label='local.interestingnotch.codex-bridge',
                                      ProgramArguments=['old-bridge'], EnvironmentVariables={'CODEX_HOME':'preserved'}))
        for scenario in ['preflight-failure', 'bootstrap-failure', 'success']:
            plist.write_bytes(previous)
            launches = []
            def run(command, **kwargs):
                if command[0] != 'launchctl':
                    return original_run(command, **kwargs)
                launches.append(command)
                if scenario == 'bootstrap-failure' and command[1] == 'bootstrap' and sum(c[1] == 'bootstrap' for c in launches) == 1:
                    raise subprocess.CalledProcessError(1, command)
                return subprocess.CompletedProcess(command, 0)
            child = Mock()
            child.poll.return_value = 1 if scenario == 'preflight-failure' else None
            with patch.object(Path, 'home', return_value=home), \
                 patch.object(sys, 'argv', ['installer', '--binary', str(binary.resolve())]), \
                 patch('subprocess.run', side_effect=run), \
                 patch('subprocess.Popen', side_effect=lambda command, **kwargs: original_popen(command, **kwargs) if command[0] == 'codesign' else child), \
                 patch('json.load', return_value=dict(connected=False, tasks=[], replyToken='x'*43)), \
                 patch('urllib.request.build_opener'), patch('builtins.print'):
                try:
                    runpy.run_path(str(ROOT / 'scripts/codex-notch-bridge-install.py'), run_name='__main__')
                    assert scenario == 'success'
                except (RuntimeError, subprocess.CalledProcessError):
                    assert scenario != 'success'
            if scenario == 'success':
                installed = plistlib.loads(plist.read_bytes())
                assert installed['EnvironmentVariables']['CODEX_HOME'] == (os.environ.get('CODEX_HOME') or 'preserved')
                assert Path(installed['ProgramArguments'][0]).is_file()
            else:
                assert plist.read_bytes() == previous
            if scenario == 'preflight-failure':
                assert not launches, 'Preflight failure stopped the working service'
            elif scenario == 'bootstrap-failure':
                assert [c[1] for c in launches] == ['bootout', 'bootstrap', 'bootout', 'bootstrap']
    print('PASS: installer preflight isolation, failed-launch rollback, successful install and preserved environment')


def check_http_persistence(port, token):
    conn = HTTPConnection('127.0.0.1', port, timeout=4)
    try:
        connection = None
        for index in range(32):
            conn.request('GET', '/state')
            response = conn.getresponse()
            assert response.status == 200 and isinstance(json.loads(response.read()), dict)
            if index == 0:
                connection = conn.sock
            if index < 31:
                assert conn.sock is connection and response.getheader('Connection') == 'keep-alive'
            else:
                assert response.getheader('Connection') == 'close' and conn.sock is None
        conn.request('GET', '/state')
        response = conn.getresponse(); response.read()
        assert conn.sock is not connection, 'Request limit must release the old socket'
        conn.request('POST', '/answer', body=b'{}', headers={'X-Notch-Token': 'invalid'})
        response = conn.getresponse(); response.read()
        assert response.status == 403 and response.getheader('Connection') == 'close'
    finally:
        conn.close()

    request = f'GET /state HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n\r\n'.encode()
    def response(stream):
        status = int(stream.readline().split()[1])
        headers = {}
        while True:
            line = stream.readline()
            if line == b'\r\n': break
            assert line, 'Incomplete response headers'
            key, value = line.decode().split(':', 1); headers[key.lower()] = value.strip()
        body = stream.read(int(headers['content-length']))
        assert isinstance(json.loads(body), dict)
        return status, headers
    with socket.create_connection(('127.0.0.1', port), timeout=4) as peer:
        stream = peer.makefile('rb')
        try:
            # A partial header followed by pipelined reads must retain all buffered bytes.
            peer.sendall(request[:13]); time.sleep(.02)
            peer.sendall(request[13:] + request + request.replace(b'\r\n\r\n', b'\r\nConnection: keep-alive, CLOSE\r\n\r\n'))
            assert response(stream)[1]['connection'] == 'keep-alive'
            assert response(stream)[1]['connection'] == 'keep-alive'
            assert response(stream)[1]['connection'] == 'close'
            assert stream.read(1) == b''
        finally: stream.close()
    for change, expected in [
        (lambda r: r.replace(b'HTTP/1.1', b'HTTP/1.0'), 200),
        (lambda r: r.replace(b'\r\n\r\n', b'\r\nContent-Length: 1\r\n\r\nx') + request, 200),
        (lambda r: r.replace(b'\r\n\r\n', b'\r\nOrigin: https://invalid.example\r\n\r\n'), 403),
        (lambda r: r.replace(b'\r\n\r\n', b'\r\nTransfer-Encoding: chunked\r\n\r\n'), 403),
    ]:
        with socket.create_connection(('127.0.0.1', port), timeout=4) as peer:
            stream = peer.makefile('rb')
            try:
                peer.sendall(change(request)); status, headers = response(stream)
                assert status == expected and headers['connection'] == 'close'
                try: assert stream.read(1) == b''
                except ConnectionResetError: pass  # Closing with unread invalid bytes may reset TCP.
            finally: stream.close()
    with socket.create_connection(('127.0.0.1', port), timeout=4) as peer:
        stream = peer.makefile('rb')
        try:
            peer.sendall(request); assert response(stream)[0] == 200
            before = time.monotonic(); assert stream.read(1) == b''
            assert 1.5 < time.monotonic() - before < 3.5, 'Idle persistent socket must release its worker slot'
        finally: stream.close()
    with socket.create_connection(('127.0.0.1', port), timeout=4) as peer:
        stream = peer.makefile('rb')
        try:
            peer.sendall(request); assert response(stream)[0] == 200
            post = f'POST /answer HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nX-Notch-Token: {token}\r\nContent-Length: 2\r\n\r\n'.encode()
            peer.sendall(post + b'{'); time.sleep(2.7); peer.sendall(b'}')
            status, headers = response(stream)
            assert status == 409 and headers['connection'] == 'close', 'A reused connection must preserve the 5 s reply-body allowance'
        finally: stream.close()
    print('PASS: persistent GET reuse/limit, fragmented/pipelined headers, close/HTTP1.0/body rules, origin/transfer guards, POST isolation/body timeout and idle expiry')


def main():
    binary = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / 'build/CodexBridge/codex-notch-bridge'
    if not binary.is_file():
        raise SystemExit(f'Build the native bridge first or pass its executable path: {binary}')
    check_installer(binary)
    with tempfile.TemporaryDirectory(prefix='notch-ipc-', dir='/tmp') as directory:
        home = Path(directory)
        (home / 'ipc').mkdir()
        with sqlite3.connect(home / 'state_5.sqlite') as db:
            db.execute('CREATE TABLE threads (id TEXT, archived INTEGER, updated_at INTEGER)')
            db.execute('INSERT INTO threads VALUES (?, 0, 1)', (TASK,))
        remote_task = '22222222-2222-4222-8222-222222222222'
        (home / '.codex-global-state.json').write_text(json.dumps({
            'thread-project-membership-host-ids': {remote_task: 'remote-startup'},
            'thread-project-assignments': {'invalid-id': {'hostId': 'remote-startup'}},
            'private-unrelated-field': 'PRIVATE',
        }))
        fake = home / 'codex'
        fake.write_text('''#!/usr/bin/python3
import json,sys,time,os
from pathlib import Path
store=Path(os.environ["CODEX_HOME"])/"test-queue.json"
experimental=False
for line in sys.stdin:
    item=json.loads(line)
    if item.get('id') == 1:
        experimental=item["params"].get("capabilities",{}).get("experimentalApi",False)
        print(json.dumps({'id':1,'result':{}}),flush=True)
    if item.get('id') == 2 and item["method"].startswith("thread/queue/"):
        if not experimental or not store.exists():
            print(json.dumps({"id":2,"error":{"code":-32600}}),flush=True)
            continue
        params=item["params"]
        assert params["threadId"]=="11111111-1111-4111-8111-111111111111"
        assert sys.argv[1:] == ["app-server"]
        data=json.loads(store.read_text())
        if item["method"]=="thread/queue/list":
            result={"data":data,"nextCursor":None}
        else:
            assert item["method"]=="thread/queue/add"
            row={"id":"queue-id","clientUserMessageId":params["clientUserMessageId"],"input":params["input"]}
            store.write_text(json.dumps(data+[row]))
            result={"queuedSubmission":row}
        print(json.dumps({"id":2,"result":result}),flush=True)
        continue
    if item.get('id') == 2:
        print(json.dumps({'id':2,'result':{'rateLimitsByLimitId':{'codex':{'planType':'plus',
            'primary':{'usedPercent':25,'windowDurationMins':300,'resetsAt':time.time()+600},
            'secondary':{'usedPercent':40,'windowDurationMins':10080,'resetsAt':time.time()+600}}}}}),flush=True)
''')
        fake.chmod(0o700)
        server = socket.socket(socket.AF_UNIX)
        server.bind(str(home / 'ipc/ipc.sock')); server.listen(); server.settimeout(0.2)
        streams, replies = queue.Queue(), queue.Queue()
        following_events, discovery_responses = queue.Queue(), queue.Queue()
        stop = threading.Event()
        sockets = []
        reply_mode = ['success']
        discovered_remote = threading.Event()

        def client(peer):
            try:
                while not stop.is_set():
                    message = receive(peer)
                    if message.get('method') == 'initialize':
                        peer.sendall(frame(dict(type='response', requestId=message['requestId'], resultType='success')))
                        if message['requestId'] == 'notch-init':
                            streams.put(peer)
                    elif message.get('method') == 'thread-stream-following-changed':
                        following_events.put(message)
                        if message['params']['hostId'] == 'remote-startup' and not discovered_remote.is_set():
                            discovered_remote.set()
                            peer.sendall(frame(dict(type='broadcast', method='thread-stream-state-changed', version=11,
                                sourceClientId='startup-owner', params=dict(hostId='remote-startup', conversationId=remote_task,
                                    change=dict(type='snapshot', revision=1, conversationState=dict(threadRuntimeStatus=dict(type='active')))))))
                    elif message.get('type') == 'client-discovery-response':
                        discovery_responses.put(message)
                    elif message.get('type') == 'request':
                        replies.put(message)
                        if reply_mode[0] == 'disconnect':
                            peer.shutdown(socket.SHUT_RDWR); peer.close(); return
                        peer.sendall(frame(dict(type='response', requestId=message['requestId'], resultType=reply_mode[0], error='rejected' if reply_mode[0] != 'success' else None)))
            except (OSError, EOFError):
                pass

        def accept():
            while not stop.is_set():
                try:
                    peer, _ = server.accept(); sockets.append(peer)
                    threading.Thread(target=client, args=(peer,), daemon=True).start()
                except socket.timeout:
                    continue
                except OSError:
                    return

        threading.Thread(target=accept, daemon=True).start()
        with socket.socket() as reserve:
            reserve.bind(('127.0.0.1', 0)); port = reserve.getsockname()[1]
        env = dict(os.environ, CODEX_HOME=str(home), CODEX_BRIDGE_CODEX_PATH=str(fake))
        process = subprocess.Popen([str(binary), '--port', str(port)], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        def http(method='GET', path='/state', data=None, headers=None):
            conn = HTTPConnection('127.0.0.1', port, timeout=3)
            try:
                conn.request(method, path, body=json.dumps(data).encode() if data is not None else None, headers=headers or {})
                response = conn.getresponse()
                body = response.read()
                return response.status, json.loads(body) if body else {}
            finally:
                conn.close()

        def expect(predicate):
            end = time.monotonic() + 6
            value = None
            while time.monotonic() < end:
                assert process.poll() is None, process.stderr.read().decode()
                try:
                    status, value = http()
                    if status == 200 and predicate(value):
                        return value
                except OSError:
                    pass
                time.sleep(.02)
            raise AssertionError(value)

        try:
            peer = streams.get(timeout=6)
            snapshot = expect(lambda v: v['connected'] and v['fuel'] is not None)
            assert snapshot['fuel']['remainingPercent'] == 75
            assert len(snapshot['allowances']) == 2
            check_http_persistence(port, snapshot['replyToken'])
            token = snapshot['replyToken']
            assert len(token) >= 40
            snapshot = expect(lambda v: any(t['hostId'] == 'remote-startup' for t in v['tasks']))
            assert 'PRIVATE' not in json.dumps(snapshot), 'Discovery retained unrelated desktop data'

            def expect_local_follow(reason):
                end = time.monotonic() + 2
                while time.monotonic() < end:
                    try:
                        message = following_events.get(timeout=max(.001, end - time.monotonic()))
                    except queue.Empty:
                        break
                    params = message['params']
                    if params.get('hostId') == 'local' and params.get('conversationId') == TASK:
                        assert params.get('following') is True
                        return
                raise AssertionError(reason)

            # An owner may start after discovery or reload without disconnecting the IPC socket.
            # It must be able to rediscover a follower even before that follower has any snapshot.
            expect_local_follow('Initial discovery did not subscribe the local fixture')
            for attempt in range(2):
                peer.sendall(frame(dict(type='broadcast', method='thread-stream-following-status-requested', version=1,
                    sourceClientId='owner', params=dict(hostId='local', conversationId=TASK))))
                expect_local_follow(f'Known subscription ignored owner status request {attempt + 1}')

            # A discovery response is an ordering barrier: the preceding echo has been handled.
            # Reaffirming every following-changed notification would create a broadcast loop.
            peer.sendall(frame(dict(type='broadcast', method='thread-stream-following-changed', version=1,
                sourceClientId='other-follower', params=dict(hostId='local', conversationId=TASK, following=True)))
                + frame(dict(type='client-discovery-request', requestId='following-echo-barrier')))
            assert discovery_responses.get(timeout=2)['requestId'] == 'following-echo-barrier'
            assert following_events.empty(), 'Following-changed echo unnecessarily reannounced the subscription'
            print('PASS: known subscriptions answer repeated owner status requests without following-changed echo loops')

            peer.sendall(frame(dict(type='broadcast', method='thread-stream-state-changed', version=11,
                sourceClientId='startup-owner', params=dict(hostId='remote-startup', conversationId=remote_task,
                    change=dict(type='snapshot', revision=2, conversationState=dict(threadRuntimeStatus=dict(type='idle')))))))
            expect(lambda v: not v['tasks'])
            peer.sendall(frame(dict(type='broadcast', method='client-status-changed',
                params=dict(clientId='startup-owner', status='disconnected'))))
            expect(lambda v: not v['idleTaskIds'])
            def emit(change, version=11, host='local'):
                message = dict(type='broadcast', method='thread-stream-state-changed', version=version,
                               sourceClientId='owner', params=dict(hostId=host, conversationId=TASK, change=change))
                payload = frame(message)
                peer.sendall(payload[:2]); peer.sendall(payload[2:])

            def state(runtime, revision, **values):
                emit(dict(type='snapshot', revision=revision, conversationState=dict(threadRuntimeStatus=runtime, **values)))

            state(dict(type='active'), 1, latestThreadSettings=dict(effort='high', model='gpt-6-astra', serviceTier='priority', cwd='PRIVATE'))
            snapshot = expect(lambda v: len(v['tasks']) == 1)
            assert snapshot['tasks'][0]['state'] == 'running' and 'PRIVATE' not in json.dumps(snapshot)
            assert snapshot['tasks'][0]['serviceTier'] == 'priority' and snapshot['tasks'][0]['model'] == 'gpt-6-astra'
            emit(dict(type='patches', baseRevision=1, revision=2, patches=[dict(op='add', path=['threadRuntimeStatus','activeFlags',0], value='waitingOnApproval'), dict(op='remove', path=['latestThreadSettings','serviceTier'])]))
            snapshot = expect(lambda v: v['tasks'] and not v['tasks'][0]['isRunning'])
            assert snapshot['tasks'][0]['serviceTier'] is None
            emit(dict(type='patches', baseRevision=2, revision=3, patches=[dict(op='remove', path=['threadRuntimeStatus','activeFlags',0])]))
            expect(lambda v: v['tasks'] and v['tasks'][0]['isRunning'])
            emit(dict(type='patches', baseRevision=99, revision=100, patches=[]))
            snapshot = expect(lambda v: not v['tasks'])
            assert not snapshot['idleTaskIds'], 'A revision gap is not completion'

            # A live native request is independent of runtime flags and cannot be answered as an async chat question.
            state(dict(type='active'), 4, requests=[dict(id=41, method='item/tool/requestUserInput', params=dict(prompt='PRIVATE'))])
            native = expect(lambda v: v['tasks'] and v['tasks'][0]['pendingQuestionIds'])['tasks'][0]
            assert native['state'] == 'waiting' and not native['isRunning']
            assert 'PRIVATE' not in json.dumps(native) and native['questions'][0]['replyable'] is False
            assert http('POST', '/answer', dict(hostId='local', taskId=TASK, questionId=native['pendingQuestionIds'][0], answer='A'),
                        {'X-Notch-Token': token})[0] == 409
            assert replies.empty(), 'Native approval/input was incorrectly sent as a chat reply'
            emit(dict(type='patches', baseRevision=4, revision=4.5, patches=[dict(op='remove', path=['requests', 0])]))
            expect(lambda v: v['tasks'] and v['tasks'][0]['isRunning'] and not v['tasks'][0]['pendingQuestionIds'])
            question = dict(type='agentMessage', id='q1', questions=[dict(title='Fixture question', options=['A','B'])])
            state(dict(type='active'), 5, turns=[dict(items=[question])])
            snapshot = expect(lambda v: v['tasks'] and v['tasks'][0]['pendingQuestionIds'])
            item = snapshot['tasks'][0]
            assert item['state'] == 'waiting' and item['isRunning']
            request = dict(hostId='local', taskId=TASK, questionId=item['pendingQuestionIds'][0], answer='PRIVATE_ANSWER')
            assert http('GET', headers={'Origin':'https://example.com'})[0] == 403
            assert http('GET', headers={'Host':'example.com'})[0] == 403
            assert http('POST', '/answer', request)[0] == 403
            assert http('POST', '/answer', request, {'X-Notch-Token':'wrong'})[0] == 403
            auth = {'X-Notch-Token':token}
            assert http('POST', '/answer', dict(request, questionId='stale'), auth)[0] == 409
            assert http('POST', '/answer', request, auth) == (200, {'accepted':True})
            sent = replies.get(timeout=2)
            assert sent['method'] == 'thread-follower-steer-turn' and sent['version'] == 1
            assert sent['params']['restoreMessage']['context'] == {}
            assert 'PRIVATE_ANSWER' not in json.dumps(http()[1])
            assert http('POST', '/answer', request, auth)[0] == 409
            assert replies.empty(), 'Duplicate submission reached Codex'
            question['id'] = 'q2'
            state(dict(type='idle'), 6, turns=[dict(items=[question])])
            snapshot = expect(lambda v: v['idleTaskIds'])
            assert snapshot['tasks'][0]['state'] == 'waiting' and not snapshot['tasks'][0]['isRunning']
            request['questionId'] = snapshot['tasks'][0]['pendingQuestionIds'][0]
            assert http('POST', '/answer', request, auth)[0] == 200
            sent = replies.get(timeout=2)
            assert sent['method'] == 'thread-follower-start-turn' and sent['params']['turnStart']['context']['inheritThreadSettings']
            question['id'] = 'q3'
            state(dict(type='active'), 7, turns=[dict(items=[question])])
            snapshot = expect(lambda v: v['tasks'] and 'q3' in v['tasks'][0]['pendingQuestionIds'][0])
            request['questionId'] = snapshot['tasks'][0]['pendingQuestionIds'][0]
            reply_mode[0] = 'disconnect'
            assert http('POST', '/answer', request, auth)[0] == 409
            replies.get(timeout=2)
            assert http('POST', '/answer', request, auth)[0] == 409 and replies.empty()

            # A definite rejection permits retry; a remote task uses its host-aware RPC.
            question['id'] = 'remote-question'
            emit(dict(type='snapshot', revision=1, conversationState=dict(
                threadRuntimeStatus=dict(type='active'), latestThreadSettings=dict(model='gpt-6-luna', effort='ultra', serviceTier='priority'), turns=[dict(items=[question])])), host='remote-test')
            snapshot = expect(lambda v: any(t['hostId'] == 'remote-test' for t in v['tasks']))
            remote = next(t for t in snapshot['tasks'] if t['hostId'] == 'remote-test')
            assert (remote['model'], remote['reasoningEffort'], remote['serviceTier']) == ('gpt-6-luna', 'ultra', 'priority')
            local = next(t for t in snapshot['tasks'] if t['hostId'] == 'local')
            assert local['serviceTier'] is None and local['model'] is None, 'Metadata leaked between hosts sharing a conversation ID'
            request = dict(request, hostId='remote-test', questionId=remote['pendingQuestionIds'][0])
            reply_mode[0] = 'error'
            assert http('POST', '/answer', request, auth)[0] == 409
            sent = replies.get(timeout=2)
            assert sent['version'] == 2 and sent['hostId'] == 'remote-test' and sent['targetClientId'] == 'owner'
            reply_mode[0] = 'success'
            assert http('POST', '/answer', request, auth)[0] == 200
            replies.get(timeout=2)
            assert http('POST', '/answer', dict(request, answer='x' * 4001), auth)[0] == 409
            assert http('POST', '/answer', request, dict(auth, Origin='https://example.com'))[0] == 403
            assert http('POST', '/answer', request, dict(auth, **{'Transfer-Encoding':'chunked'}))[0] == 403

            peer.sendall(frame(dict(type='broadcast', method='client-status-changed', params=dict(clientId='owner', status='disconnected'))))
            snapshot = expect(lambda v: not v['tasks'])
            assert not snapshot['idleTaskIds']
            peer.shutdown(socket.SHUT_RDWR); peer.close()
            expect(lambda v: not v['connected'])
            peer = streams.get(timeout=6)
            expect(lambda v: v['connected'])
            state(dict(type='active'), 1)
            expect(lambda v: v['tasks'])
            emit(dict(type='snapshot', revision=2, conversationState={}), version=999)
            expect(lambda v: not v['connected'] and not v['tasks'])
            # ChatGPT may only have an event journal, with a stale or absent desktop socket.
            (home / 'ipc/ipc.sock').rename(home / 'ipc/offline.sock')
            sessions = home / 'sessions'
            sessions.mkdir()
            journal = sessions / ('rollout-test-' + TASK + '.jsonl')
            with sqlite3.connect(home / 'state_5.sqlite') as db:
                for name in ('agent_role', 'model', 'model_provider', 'reasoning_effort', 'rollout_path'):
                    db.execute(f'ALTER TABLE threads ADD COLUMN {name} TEXT')
                db.execute('UPDATE threads SET rollout_path=?,model=?,reasoning_effort=?', (str(journal), 'test-model', 'high'))

            def event(kind, message, age=0, **payload):
                import datetime
                now = datetime.datetime.now(datetime.timezone.utc)
                stamp = (now - datetime.timedelta(seconds=age)).isoformat(timespec='milliseconds').replace('+00:00', 'Z')
                with journal.open('a') as f:
                    f.write(json.dumps(dict(type=kind, timestamp=stamp, payload=dict(type=message, **payload))) + '\n')
            event('event_msg', 'task_started')
            local = expect(lambda v: v.get('localReadOnly') and v['connected'] and v['tasks'])
            assert local['tasks'][0]['state'] == 'running' and local['tasks'][0]['reasoningEffort'] == 'high'
            event('response_item', 'function_call', call_id='call_a', name='request_user_input_async',
                  arguments=json.dumps(dict(questions=[dict(title='PRIVATE')])))
            event('response_item', 'function_call_output', call_id='call_a', output='PRIVATE')
            question = expect(lambda v: v['tasks'] and v['tasks'][0]['state'] == 'waiting')['tasks'][0]['questions'][0]
            assert question['replyable'] is False and 'PRIVATE' not in json.dumps(http()[1])
            assert http('POST', '/answer', dict(hostId='local', taskId=TASK, questionId=question['id'], answer='A'), auth)[0] == 409
            response = '<send_user_message_question_reply>' + json.dumps([dict(questionItemId=question['id'])]) + '</send_user_message_question_reply>'
            event('response_item', 'message', role='user', content=[dict(type='input_text', text=response)])
            expect(lambda v: v['tasks'] and v['tasks'][0]['state'] == 'running')
            event('event_msg', 'task_complete')
            expect(lambda v: 'local/' + TASK in v['idleTaskIds'] and not v['tasks'])
            event('event_msg', 'task_started')
            event('event_msg', 'turn_aborted')
            event('event_msg', 'item_completed', turn_id='aborted')
            expect(lambda v: v['connected'] and not v['tasks'] and not v['idleTaskIds'])
            event('event_msg', 'task_started')
            expect(lambda v: v['connected'] and v['tasks'])
            event('event_msg', 'task_started', age=400)
            expect(lambda v: v['connected'] and not v['tasks'] and not v['idleTaskIds'])
            journal.rename(home / journal.name)
            journal.symlink_to(home / journal.name)
            expect(lambda v: not v['connected'] and not v['tasks'])
            journal.unlink()
            store = home / 'test-queue.json'
            store.write_text('[]')
            with sqlite3.connect(home / 'state_5.sqlite') as db:
                db.execute("UPDATE threads SET reasoning_effort='persistent'")
            event('event_msg', 'task_started', turn_id='active')
            event('event_msg', 'task_complete', turn_id='older')
            event('response_item', 'function_call', name='request_user_input_async', call_id='call_real',
                  arguments=json.dumps(dict(questions=[dict(title='Choice?', options=['Blue', 'Purple'], private='PRIVATE'),
                                                      dict(title='More?')])))
            event('response_item', 'function_call_output', call_id='call_real', output='PRIVATE')
            def restart(*, idle=False):
                nonlocal process
                process.terminate()
                process.wait(timeout=5)
                process = subprocess.Popen([str(binary), '--port', str(port)], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
                return expect(lambda v: v.get('localQueue') and v['connected'] and (idle or v['tasks']))
            local = restart()
            task = local['tasks'][0]
            questions = task['questions']
            assert task['reasoningEffort'] == 'persistent' and task['isRunning'] and not local['localReadOnly']
            assert len(questions) == 2 and 'PRIVATE' not in json.dumps(local)
            assert questions[0]['options'] == ['Blue','Purple'] and questions[0]['title'] == 'Choice?'
            answer = dict(hostId='local', taskId=TASK, questionId=questions[0]['id'], answer='Blue')
            def reply(snapshot, body):
                return http('POST','/answer',body,{'X-Notch-Token':snapshot['replyToken']})
            assert reply(local,{**answer,'hostId':'other'})[0]==409
            assert reply(local,{**answer,'questionId':'no-such-question'})[0]==409
            assert reply(local,answer)==(200,dict(accepted=True,queued=True))
            assert reply(local,answer)[0]==409
            local = restart()
            assert reply(local,answer)[0]==200 and len(json.loads(store.read_text()))==1
            assert reply(local,{**answer,'answer':'Purple'})[0]==409
            sent = json.loads(store.read_text())[0]['input'][0]['text']
            assert json.loads(sent.splitlines()[1]) == [dict(questionItemId=questions[0]['id'],question='Choice?',answer='Blue')]
            event('event_msg','task_complete',turn_id='active')
            idle = expect(lambda v: v['tasks'] and not v['tasks'][0]['isRunning'])
            assert idle['tasks'][0]['state']=='waiting' and 'local/'+TASK in idle['idleTaskIds']
            event('event_msg','task_started',turn_id='next')
            event('response_item','message',role='user',content=[dict(type='input_text',text=sent)])
            remaining = expect(lambda v: v['tasks'] and v['tasks'][0]['questions']==questions[1:])
            assert remaining['tasks'][0]['isRunning'] and reply(remaining,answer)[0]==409
            event('event_msg','turn_aborted',turn_id='next')
            cancelled = expect(lambda v: 'local/'+TASK in v.get('interruptedTaskIds',[]))
            assert not cancelled['tasks'] and not cancelled['idleTaskIds']
            assert len(json.loads(store.read_text()))==1
            event('event_msg', 'task_started', age=400, turn_id='old')
            assert not restart(idle=True)['tasks']
            event('event_msg', 'task_started', turn_id='large')
            event('response_item', 'function_call', name='request_user_input_async', call_id='long',
                  arguments=json.dumps(dict(questions=[dict(title='Large', options=['x' * 1000] * 20)] * 14)))
            compact = expect(lambda v: v['tasks'] and v['tasks'][0]['state'] == 'waiting')
            assert 'questions' not in compact['tasks'][0] and len(json.dumps(compact)) < 256000
            print('PASS: queue available on idle restart, oversized prompts fall back to Codex')
            print('PASS: local queued replies, receipt, repeat, restart, multi-question turn, interrupted and stale events')
            (home / 'ipc/offline.sock').rename(home / 'ipc/ipc.sock')
            peer = streams.get(timeout=6)
            expect(lambda v: v['connected'] and not v['localReadOnly'])
            print('PASS: local progress, private read-only question, reply receipt, idle, abort, stale task, path validation and IPC recovery')
            print('PASS: remote startup discovery, native fragmented IPC, runtime, approval, revision gap, quota, privacy, authenticated replies, duplicates, uncertain delivery, explicit rejection, remote replies, reconnect and unsupported version')
        finally:
            process.terminate()
            try: process.wait(timeout=5)
            except subprocess.TimeoutExpired: process.kill(); process.wait()
            stop.set(); server.close()
            for peer in sockets:
                try: peer.shutdown(socket.SHUT_RDWR); peer.close()
                except OSError: pass


if __name__ == '__main__':
    main()
