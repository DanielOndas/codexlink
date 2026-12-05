import json
import tempfile
import time
import unittest
from pathlib import Path
from session import Session


class ProtocolSafety(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.s = Session.__new__(Session)
        self.s.directory = Path(self.temp.name)
        self.s.requests = {}
        self.s.remote = None
        self.s.used_remote_ids = set()
        self.s.calls = {}
        self.s.busy = True
        self.s.started = time.monotonic()
        self.s.state = 'thinking'
        self.s.elapsed = 0
        self.sent = []
        self.s.send = self.sent.append

    def tearDown(self):
        self.temp.cleanup()

    def request(self, method='item/commandExecution/requestApproval', params=None):
        self.s.handle({'id':17,'method':method,'params':params or {'command':'do not export private content'}})
        return next(iter(self.s.requests))

    def reply(self, id, choice):
        (self.s.directory/'reply.json').write_text(json.dumps({'id':id,'choice':choice}))
        self.s.poll_remote()

    def test_exact_id_and_duplicate_response(self):
        token = self.request()
        self.s.input('/remote '+token+' Run the reviewed command')
        id = self.s.remote['id']
        self.reply(id+1,0)
        self.assertEqual(self.sent,[])
        self.reply(id,0)
        self.assertEqual(self.sent,[{'id':17,'result':{'decision':'accept'}}])
        self.reply(id,0)
        self.assertEqual(len(self.sent),1)

    def test_disconnect_and_expiry_leave_mac_request(self):
        token = self.request()
        self.s.input('/remote '+token+' Safe summary')
        id = self.s.remote['id']
        (self.s.directory/'cancel').touch()
        self.reply(id,0)
        self.assertIn(token,self.s.requests)
        self.assertEqual(self.sent,[])
        self.s.input('/remote '+token+' New summary')
        self.s.remote['expires'] = time.time()-1
        self.reply(self.s.remote['id'],0)
        self.assertEqual(self.sent,[])
        self.s.input('/reject '+token)
        self.assertEqual(self.sent[-1]['result'],{'decision':'decline'})

    def test_duplicate_and_resolved_server_request(self):
        token = self.request()
        self.request()
        self.assertEqual(len(self.s.requests),1)
        self.s.input('/remote '+token+' Safe summary')
        id = self.s.remote['id']
        self.s.handle({'method':'serverRequest/resolved','params':{'requestId':17}})
        self.reply(id,0)
        self.assertEqual(self.sent,[])

    def test_question_and_secret(self):
        token = self.request('item/tool/requestUserInput',{'questions':[{'id':'q','question':'Private question','isSecret':False}]})
        self.s.input('/remote '+token+' Continue?|Yes|No')
        self.reply(self.s.remote['id'],1)
        self.assertEqual(self.sent[-1],{'id':17,'result':{'answers':{'q':{'answers':['No']}}}})
        token = self.request('item/tool/requestUserInput',{'questions':[{'id':'secret','isSecret':True}]})
        self.s.input('/remote '+token+' Secret?|yes|no')
        self.assertIsNone(self.s.remote)

    def test_status_has_no_automatic_request_content(self):
        self.request()
        text = (self.s.directory/'status.json').read_text()
        self.assertNotIn('private content',text)
        self.assertEqual(json.loads(text)['state'],'waiting')

if __name__ == '__main__': unittest.main()
