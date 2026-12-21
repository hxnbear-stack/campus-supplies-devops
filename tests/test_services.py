import os
import threading
import unittest
import tempfile
from unittest.mock import patch, call
from app import server as s

class Services(unittest.TestCase):
    def test_web(self):
        self.assertIn('Reserve one',s.route('web','GET','/'))

    @patch.object(s,'call')
    def test_catalog(self, request):
        s.route('catalog','GET','/item')
        request.assert_called_once_with('db','/item')

    @patch.object(s,'call')
    def test_order(self, request):
        s.route('orders','POST','/orders')
        self.assertEqual(request.call_args_list,[call('catalog','/item'),call('db','/orders','POST')])

    @patch.object(s,'call',side_effect=TimeoutError)
    def test_failure_prevents_write(self, request):
        with self.assertRaises(TimeoutError):
            s.route('orders','POST','/orders')
        self.assertEqual(request.call_count,1)

    def test_unknown(self):
        with self.assertRaises(KeyError):
            s.route('catalog','POST','/item')

    def test_db(self):
        with tempfile.TemporaryDirectory(dir='.') as root, patch.object(s,'FILE',root+'/test.db'):
            s.initialize()
            for i in range(52):
                self.assertEqual(s.database('POST','/orders')['id'],i+1)
            s.initialize()
            rows=s.database('GET','/orders')
            self.assertEqual(len(rows),50)
            self.assertEqual(rows[0],{'id':52,'name':'Notebook'})

class ConnectionReuse(unittest.TestCase):
    """Upstream calls keep one connection per hop instead of opening one per request."""
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(dir='.')
        self.file = patch.object(s, 'FILE', self.tmp.name + '/reuse.db'); self.file.start(); s.initialize()
        self.role = patch.object(s, 'ROLE', 'db'); self.role.start()
        self.server = s.Server(('127.0.0.1', 0), s.Handler)
        self.ports = []
        accept = self.server.get_request
        self.server.get_request = lambda: (lambda r: (self.ports.append(r[1][1]), r)[1])(accept())
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.env = patch.dict(os.environ, DB_URL=f'http://127.0.0.1:{self.server.server_port}'); self.env.start()
        s.LOCAL.__dict__.clear()

    def tearDown(self):
        self.server.shutdown(); self.server.server_close()
        for p in (self.env, self.role, self.file): p.stop()
        self.tmp.cleanup()

    def test_get_reuses_one_connection(self):
        for _ in range(5):
            self.assertEqual(s.call('db', '/item')['price'], 150)
        self.assertEqual(len(self.ports), 1)

    def test_writes_never_reuse_a_connection(self):
        s.call('db', '/item')
        s.call('db', '/orders', 'POST'); s.call('db', '/orders', 'POST')
        self.assertEqual(len(self.ports), 3)
        self.assertEqual(len(s.call('db', '/orders')), 2)

    def test_server_closes_after_reuse_limit(self):
        with patch.object(s, 'MAX_REUSE', 3):
            for _ in range(7):
                s.call('db', '/item')
        self.assertEqual(len(self.ports), 3)

