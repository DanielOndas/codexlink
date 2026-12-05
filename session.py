#!/usr/bin/env python3
"""Private local app-server client. BLE receives only an allowlisted status enum."""
import argparse, json, os, queue, subprocess, sys, tempfile, threading, time, secrets
from pathlib import Path

STATES = {'idle':0,'thinking':1,'reading':2,'editing':3,'running':4,'waiting':5,'completed':6,'failed':7,'disconnected':8}

class Session:
    def __init__(self, directory, cwd, command=None):
        self.directory = Path(directory)
        self.cwd = cwd
        self.process = subprocess.Popen(command or ['codex','app-server','--stdio'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, bufsize=1)
        self.events = queue.Queue()
        self.serial = 0
        self.calls = {}
        self.requests = {}
        self.remote = None
        self.used_remote_ids = set()
        self.thread = None
        self.busy = False
        self.started = None
        self.state = 'idle'
        self.elapsed = 0
        self.write_lock = threading.Lock()
        threading.Thread(target=self.read, daemon=True).start()
        threading.Thread(target=self.drain_errors, daemon=True).start()
        self.publish()
        self.call('initialize', {'clientInfo':{'name':'codexlink','version':'0.4.0'},'capabilities':{'experimentalApi':True}})

    def read(self):
        for line in self.process.stdout:
            try: self.events.put(json.loads(line))
            except ValueError: pass
        self.events.put({'method':'local/exited'})

    def drain_errors(self):
        # Never forward server diagnostics or credentials to BLE or snapshot files.
        for _ in self.process.stderr: pass

    def send(self, value):
        with self.write_lock:
            self.process.stdin.write(json.dumps(value)+'\n')
            self.process.stdin.flush()

    def call(self, method, params):
        self.serial += 1
        self.calls[self.serial] = method
        self.send({'id':self.serial,'method':method,'params':params})

    def publish(self):
        if self.busy and self.started: self.elapsed = int(time.monotonic()-self.started)
        payload = {'state':self.state,'elapsed':self.elapsed,'updated':time.time(),'pending':len(self.requests)}
        if self.remote and time.time() >= self.remote['expires']: self.remote = None
        payload['remote'] = self.remote
        target = self.directory/'status.json'
        tmp = target.with_suffix('.tmp')
        tmp.write_text(json.dumps(payload))
        tmp.replace(target)

    def resolve(self, token, result):
        request = self.requests.pop(token, None)
        self.remote = None
        if request is None: return False
        self.send({'id':request['id'],'result':result})
        self.state = 'waiting' if self.requests else ('thinking' if self.busy else 'idle')
        self.publish()
        return True

    def handle(self, event):
        method = event.get('method','')
        p = event.get('params',{})
        if 'id' in event and not method:
            called = self.calls.pop(event['id'],None)
            if 'error' in event:
                print('\nCodex error:', event['error'].get('message','Unknown error'), flush=True)
                self.state = 'failed'; self.busy = False
            elif called == 'initialize':
                self.send({'method':'initialized'})
                self.call('thread/start',{'cwd':self.cwd})
            elif called == 'thread/start':
                self.thread = event['result']['thread']['id']
                print('\nCodex ready. Type a prompt. /quit to exit.\n› ',end='',flush=True)
        elif 'id' in event:
            if any(r['id'] == event['id'] for r in self.requests.values()): return
            import uuid
            token = uuid.uuid4().hex
            self.requests[token] = event
            self.state = 'waiting'
            print('\nREQUEST',token,method,'\n'+json.dumps(p,indent=2),flush=True)
            if method in ('item/commandExecution/requestApproval','item/fileChange/requestApproval'):
                print('/approve '+token+' or /reject '+token+'\nOptional: /remote '+token+' <safe full summary, no credentials>',flush=True)
            elif method == 'item/tool/requestUserInput':
                print('/answer '+token+' {"question_id":["answer"]}\nOptional: /remote '+token+' safe question|answer1|answer2',flush=True)
            else:
                print('Unsupported request. /quit safely stops this session.',flush=True)
        elif method == 'serverRequest/resolved':
            self.requests = {k:v for k,v in self.requests.items() if v['id'] != p.get('requestId')}
            self.state = 'waiting' if self.requests else ('thinking' if self.busy else 'idle')
        elif method == 'turn/started':
            self.started = time.monotonic(); self.busy = True; self.state = 'thinking'
        elif method in ('item/started','item/completed'):
            item = p.get('item',{}); kind = item.get('type')
            if method == 'item/started':
                self.state = {'commandExecution':'running','fileChange':'editing','reasoning':'thinking','agentMessage':'thinking'}.get(kind,'thinking')
            elif self.busy: self.state = 'thinking'
        elif method == 'item/agentMessage/delta':
            print(p.get('delta',''),end='',flush=True)
        elif method == 'turn/completed':
            self.busy = False; self.requests.clear(); self.remote = None
            self.state = 'completed' if p.get('turn',{}).get('status') == 'completed' else 'failed'
            print('\n\n› ',end='',flush=True)
        elif method == 'local/exited':
            self.state = 'failed'; self.busy = False; self.requests.clear(); self.remote = None
            print('\nCodex server stopped. Restart ./codexlink; check codex login in Terminal.',flush=True)
        if self.requests: self.state = 'waiting'
        self.publish()

    def poll_remote(self):
        cancel = self.directory/'cancel'
        if cancel.exists():
            cancel.unlink(missing_ok=True); self.remote = None
        path = self.directory/'reply.json'
        if not path.exists(): return
        try:
            reply = json.loads(path.read_text())
        except (ValueError,OSError): return
        finally: path.unlink(missing_ok=True)
        remote = self.remote
        if not remote or time.time() >= remote['expires'] or reply.get('id') != remote['id']: return
        token = remote['token']
        request = self.requests.get(token)
        choice = reply.get('choice')
        if not request or not isinstance(choice,int) or choice < 0 or choice >= len(remote['choices']): return
        if remote['kind'] == 1:
            self.resolve(token, {'decision':'accept' if choice == 0 else 'decline'})
        else:
            q = request['params']['questions'][0]
            self.resolve(token, {'answers':{q['id']:{'answers':[remote['choices'][choice]]}}})

    def input(self, line):
        if line.startswith('/remote '):
            try:
                _,token,summary = line.split(maxsplit=2)
                r = self.requests[token]
                choices = ['Approve once','Reject']
                kind = 1
                if r['method'] == 'item/tool/requestUserInput':
                    qs = r['params']['questions']
                    if len(qs) != 1 or qs[0].get('isSecret'): raise ValueError('Answer this question on the Mac')
                    # No server-provided question or option text is automatically exported.
                    # The operator supplies safe summary and safe option labels, separated by |.
                    parts = summary.split('|')
                    summary, choices = parts[0],parts[1:]
                    if not choices or len(choices)>4: raise ValueError('Supply summary|answer1|answer2 (up to four)')
                    kind = 2
                elif r['method'] not in ('item/commandExecution/requestApproval','item/fileChange/requestApproval'):
                    raise ValueError('Unsupported remote request')
                if not summary.strip() or any(not x.strip() for x in choices): raise ValueError('Empty summary or choice')
                body = summary+'\n'+'\n'.join(str(i+1)+'. '+c for i,c in enumerate(choices))
                if not body.isascii() or len(body)>900: raise ValueError('Use at most 900 ASCII characters')
                id = secrets.randbelow(0xffffffff-1)+1
                while id in self.used_remote_ids: id = secrets.randbelow(0xffffffff-1)+1
                self.used_remote_ids.add(id)
                self.remote = {'id':id,'token':token,'body':body,'choices':choices,'kind':kind,'expires':time.time()+120}
                self.publish()
                print('Published for two minutes. Verify your summary includes all relevant details and contains no credentials.')
            except (ValueError,KeyError) as e: print('Cannot publish:',e)
        elif line.startswith(('/approve ','/reject ')):
            action, token = line.split(maxsplit=1)
            r = self.requests.get(token)
            if not r or r['method'] not in ('item/commandExecution/requestApproval','item/fileChange/requestApproval'):
                print('Stale or incorrect request ID.'); return
            self.resolve(token,{'decision':'accept' if action == '/approve' else 'decline'})
        elif line.startswith('/answer '):
            try:
                _,token,body = line.split(maxsplit=2)
                r = self.requests.get(token)
                if not r or r['method'] != 'item/tool/requestUserInput': raise ValueError('Stale question ID')
                answers = json.loads(body)
                expected = {q['id'] for q in r['params']['questions']}
                if set(answers) != expected or any(not isinstance(v,list) or not all(isinstance(a,str) for a in v) for v in answers.values()): raise ValueError('Answer each question ID with an array of strings')
                self.resolve(token,{'answers':{k:{'answers':v} for k,v in answers.items()}})
            except (ValueError,TypeError) as e: print('Invalid answer:',e)
        elif line.startswith('/'):
            print('Unknown command. Use /approve ID, /reject ID, /answer ID JSON, /remote ID summary, or /quit.')
        elif line.strip():
            if not self.thread or self.busy: print('Wait for the current turn or request.'); return
            self.busy = True; self.started = time.monotonic(); self.state = 'thinking'; self.publish()
            self.call('turn/start',{'threadId':self.thread,'input':[{'type':'text','text':line}]})

    def close(self):
        self.requests.clear(); self.state = 'disconnected'; self.publish()
        self.process.terminate()
        try: self.process.wait(timeout=5)
        except subprocess.TimeoutExpired: self.process.kill(); self.process.wait()


def main():
    parser = argparse.ArgumentParser(description='CodexLink app-server terminal client')
    parser.add_argument('--app',required=True)
    args = parser.parse_args()
    print('CodexLink uses app-server: plain prompts and streamed replies. Normal Codex slash commands and full-screen UI are unavailable. Requests are answered here with exact IDs. Remote requests require /remote ID safe-summary after review. Never include credentials in a remote summary.')
    with tempfile.TemporaryDirectory(prefix='codexlink-') as directory:
        os.chmod(directory,0o700)
        session = Session(directory,os.getcwd())
        lines = queue.Queue()
        def read_input():
            for line in sys.stdin: lines.put(line.rstrip('\n'))
            lines.put('/quit')
        threading.Thread(target=read_input,daemon=True).start()
        try:
            subprocess.run(['open','-n',args.app,'--args',directory],check=True)
            while session.process.poll() is None:
                try:
                    line = lines.get_nowait()
                    if line == '/quit': break
                    session.input(line)
                except queue.Empty: pass
                session.poll_remote()
                try: session.handle(session.events.get(timeout=0.1))
                except queue.Empty: session.publish()
        except KeyboardInterrupt: pass
        finally: session.close()

if __name__ == '__main__': main()
