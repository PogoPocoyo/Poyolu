"""Exercise the native framing and actual loopback HTTP API."""
import http.client
import json
from pathlib import Path
import socket
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from uuid import uuid4
from threading import Thread

import helper


class BridgeTest(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.TemporaryDirectory()
        self.addCleanup(self.root.cleanup)
        environment = patch.dict('os.environ', {'XDG_STATE_HOME': self.root.name})
        environment.start()
        self.addCleanup(environment.stop)
        self.server = helper.ThreadingHTTPServer(('127.0.0.1', 0), helper.Handler)
        self.worker = Thread(target=self.server.serve_forever, daemon=True)
        self.worker.start()
        self.addCleanup(self.shutdown)

    def shutdown(self):
        self.server.shutdown()
        self.server.server_close()
        self.worker.join()

    def cli(self, *args, input=None):
        return subprocess.check_output([sys.executable, str(Path(helper.__file__).resolve()), *args], input=input)

    def native(self, **packet):
        body = json.dumps(packet).encode()
        frame = self.cli('host.json', helper.EXTENSION, input=struct.pack('@I', len(body)) + body)
        self.assertEqual(len(frame[4:]), struct.unpack('@I', frame[:4])[0])
        return json.loads(frame[4:])

    def call(self, path, payload=None, token=None):
        connection = http.client.HTTPConnection('127.0.0.1', self.server.server_port, timeout=3)
        headers = {'Content-Type': 'application/json'}
        if token:
            headers['Authorization'] = 'Bearer ' + token
        try:
            connection.request('GET' if payload is None else 'POST', '/v1/' + path,
                               None if payload is None else json.dumps(payload), headers)
            response = connection.getresponse()
            return response.status, json.loads(response.read())
        finally:
            connection.close()

    def code(self):
        return self.cli('pair', 'https://arch.example.ts.net').decode().strip().split('#')[1]

    def pair(self):
        status, reply = self.call('pair', {'code': self.code()})
        self.assertEqual(status, 200)
        return reply['token']

    def test_pair_once_auth_and_revoke(self):
        code = self.code()
        self.assertEqual(self.call('inbox')[0], 401)
        self.assertEqual(self.call('pair', {'code': 'A' * 43})[0], 401)
        status, reply = self.call('pair', {'code': code})
        self.assertEqual(status, 200)
        token = reply['token']
        self.assertEqual(self.call('pair', {'code': code})[0], 401)
        self.assertEqual(self.call('inbox', token=token), (200, {'links': []}))
        self.cli('revoke')
        self.assertEqual(self.call('inbox', token=token)[0], 401)
        path = helper.state_dir() / 'links.sqlite3'
        self.assertEqual(path.stat().st_mode & 0o777, 0o600)

    def test_link_round_trip_both_directions(self):
        token = self.pair()
        self.assertEqual(self.native(action='send', url='https://example.com/zen', title='Desktop'), {'ok': True})
        links = self.call('inbox', token=token)[1]['links']
        self.assertEqual([link['title'] for link in links], ['Desktop'])
        self.assertEqual(self.call('dismiss', {'id': links[0]['id']}, token)[0], 200)
        self.assertEqual(self.call('inbox', token=token)[1]['links'], [])
        link = {'id': str(uuid4()).upper(), 'url': 'https://example.com/phone', 'title': 'Phone'}
        for _ in range(2):
            self.assertEqual(self.call('send', link, token)[0], 200)
        self.assertEqual(self.native(action='inbox')['links'], [dict(link, id=link['id'].lower())])
        self.assertEqual(self.native(action='dismiss', id=link['id']), {'ok': True})
        self.assertEqual(self.call('send', link, token)[0], 200)
        self.assertEqual(self.native(action='inbox')['links'], [])

    def test_reject_private_schemes_credentials_and_expire(self):
        token = self.pair()
        for url in ('file:///tmp/secret', 'about:config', 'javascript:alert(1)',
                    'https://user:secret@example.com', 'https://example.com/\x00'):
            with self.subTest(url=url):
                self.assertEqual(self.call('send', {'id': str(uuid4()), 'url': url}, token)[0], 400)
                self.assertIn('error', self.native(action='send', url=url))
        code = self.code()
        with helper.database() as (db, now):
            db.execute("UPDATE secrets SET expires=? WHERE kind='pair'", (now-1,))
        self.assertEqual(self.call('pair', {'code': code})[0], 401)
        self.assertEqual(self.native(action='inbox')['links'], [])

    def test_repair_rotates_credentials_and_clears_inbox(self):
        old_token = self.pair()
        self.native(action='send', url='https://example.com')
        new_token = self.pair()
        self.assertNotEqual(old_token, new_token)
        self.assertEqual(self.call('inbox', token=old_token)[0], 401)
        self.assertEqual(self.call('inbox', token=new_token)[1]['links'], [])

    def test_request_does_not_hold_database_lock_while_slow_sender_connects(self):
        token = self.pair()
        with socket.create_connection(('127.0.0.1', self.server.server_port)) as slow:
            slow.sendall(b'POST /v1/send HTTP/1.1\r\nContent-Type: application/json\r\nContent-Length: 10\r\n\r\n{')
            self.assertEqual(self.call('inbox', token=token)[0], 200)


if __name__ == '__main__':
    unittest.main()
