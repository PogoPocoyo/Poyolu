#!/usr/bin/env python3
"""Local Zen native messenger and loopback API for Tailscale Serve."""
import argparse
from contextlib import contextmanager
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import secrets
import sqlite3
import struct
import subprocess
import sys
import time
from urllib.parse import urlsplit
from uuid import UUID, uuid4

MAX_BODY = 16384
MAX_LINKS = 100
TTL = 7 * 86400
HOST = 'app.poyolu.sendtab'
EXTENSION = 'send-tab@poyolu.app'
TOKEN = re.compile(r'[A-Za-z0-9_-]{43}')
TAILNET = re.compile(r'https://[a-z0-9-]+(?:\.[a-z0-9-]+)+\.ts\.net')


def state_dir():
    return Path(os.environ.get('XDG_STATE_HOME', Path.home() / '.local/state')) / 'poyolu-send-tab'


@contextmanager
def database():
    os.umask(0o077)  # also applies to SQLite's journal files
    state_dir().mkdir(mode=0o700, parents=True, exist_ok=True)
    db = sqlite3.connect(state_dir() / 'links.sqlite3')
    try:
        db.executescript("""
            CREATE TABLE IF NOT EXISTS secrets(kind TEXT PRIMARY KEY, digest TEXT, expires INTEGER);
            CREATE TABLE IF NOT EXISTS links(id TEXT PRIMARY KEY, side TEXT, url TEXT, title TEXT,
                created INTEGER, removed INTEGER DEFAULT 0);
        """)
        with db:
            db.execute('BEGIN IMMEDIATE')
            now = int(time.time())
            db.execute('DELETE FROM links WHERE created < ?', (now - TTL,))
            yield db, now
    finally:
        db.close()


def digest(value):
    return hashlib.sha256(value.encode('ascii')).hexdigest()


class BadRequest(ValueError):
    pass


def identifier(payload):
    raw = payload.get('id')
    if not isinstance(raw, str):
        raise BadRequest('Invalid link ID.')
    return str(UUID(raw))


def validate_link(payload):
    url, title = payload.get('url'), payload.get('title', '')
    if not isinstance(url, str) or not isinstance(title, str) or len(url.encode()) > 4096:
        raise BadRequest('Invalid link.')
    if any(c.isspace() or ord(c) < 32 or ord(c) == 127 for c in url) or '\\' in url:
        raise BadRequest('Invalid link.')
    parts = urlsplit(url)
    if parts.scheme not in ('https', 'http') or not parts.hostname or parts.username is not None:
        raise BadRequest('Only regular web links can be sent.')
    return url, title[:200]


def enqueue(db, now, side, key, url, title):
    existing = db.execute('SELECT side, url, title, removed FROM links WHERE id=?', (key,)).fetchone()
    if existing:
        if not (existing[0] == side and (existing[3] or existing[1:3] == (url, title))):
            raise BadRequest('Link ID already exists.')
        return
    count = db.execute('SELECT count(*) FROM links WHERE side=? AND removed=0', (side,)).fetchone()[0]
    if count >= MAX_LINKS:
        raise BadRequest('Inbox is full.')
    db.execute('INSERT INTO links(id,side,url,title,created) VALUES(?,?,?,?,?)',
               (key, side, url, title, now))


def inbox(db, side):
    return [dict(zip(('id', 'url', 'title'), row)) for row in db.execute(
        'SELECT id,url,title FROM links WHERE side=? AND removed=0 ORDER BY created DESC, rowid DESC', (side,))]


def dismiss(db, side, key):
    # Clear link contents immediately but retain its ID for idempotent retries.
    db.execute("UPDATE links SET removed=1,url='',title='' WHERE side=? AND id=?", (side, key))


def authorize(db, value):
    token = value.removeprefix('Bearer ') if value.startswith('Bearer ') else ''
    row = db.execute("SELECT digest FROM secrets WHERE kind='phone'").fetchone()
    return bool(row and TOKEN.fullmatch(token) and secrets.compare_digest(row[0], digest(token)))


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_args):
        pass  # Do not log activity or secrets.

    def setup(self):
        super().setup()
        self.connection.settimeout(10)

    def reply(self, status, response):
        body = json.dumps(response, ensure_ascii=True).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def body(self):
        if self.headers.get('Content-Type', '').split(';')[0] != 'application/json':
            raise BadRequest('Expected JSON.')
        size = int(self.headers.get('Content-Length', '0'))
        if not 0 < size <= MAX_BODY or self.headers.get('Transfer-Encoding'):
            raise BadRequest('Invalid body length.')
        raw = self.rfile.read(size)
        if len(raw) != size:
            raise BadRequest('Incomplete request.')
        body = json.loads(raw)
        if not isinstance(body, dict):
            raise BadRequest('Expected a JSON object.')
        return body

    def do_GET(self):
        self.route()

    def do_POST(self):
        self.route()

    def route(self):
        route = (self.command, self.path)
        try:
            # Read before taking a SQLite lock, and commit before replying.
            body = self.body() if self.command == 'POST' else {}
            with database() as (db, now):
                if route == ('POST', '/v1/pair'):
                    value = body.get('code')
                    row = db.execute("SELECT digest,expires FROM secrets WHERE kind='pair'").fetchone()
                    if not (row and row[1] > now and isinstance(value, str) and TOKEN.fullmatch(value)
                            and secrets.compare_digest(row[0], digest(value))):
                        status, response = 401, {'error': 'Pairing code is invalid or expired.'}
                    else:
                        token = secrets.token_urlsafe(32)
                        if db.execute("SELECT 1 FROM secrets WHERE kind='phone'").fetchone():
                            db.execute('DELETE FROM links')
                        db.execute('DELETE FROM secrets')
                        db.execute("INSERT INTO secrets VALUES('phone',?,0)", (digest(token),))
                        status, response = 200, {'token': token}
                elif not authorize(db, self.headers.get('Authorization', '')):
                    status, response = 401, {'error': 'Pair this iPhone again.'}
                elif route == ('GET', '/v1/inbox'):
                    status, response = 200, {'links': inbox(db, 'phone')}
                elif route == ('POST', '/v1/send'):
                    enqueue(db, now, 'desktop', identifier(body), *validate_link(body))
                    status, response = 200, {'ok': True}
                elif route == ('POST', '/v1/dismiss'):
                    dismiss(db, 'phone', identifier(body))
                    status, response = 200, {'ok': True}
                else:
                    status, response = 404, {'error': 'Not found.'}
        except TimeoutError:
            return
        except (ValueError, UnicodeError, OverflowError):
            status, response = 400, {'error': 'Invalid request.'}
        try:
            self.reply(status, response)
        except (BrokenPipeError, ConnectionResetError, TimeoutError):
            pass


def native_message():
    prefix = sys.stdin.buffer.read(4)
    if len(prefix) != 4:
        return
    size = struct.unpack('@I', prefix)[0]
    if not 0 < size <= MAX_BODY:
        return
    try:
        payload = json.loads(sys.stdin.buffer.read(size))
        if not isinstance(payload, dict):
            raise BadRequest('Invalid message.')
        with database() as (db, now):
            action = payload.get('action')
            if action == 'send':
                if not db.execute("SELECT 1 FROM secrets WHERE kind='phone'").fetchone():
                    raise BadRequest('Pair your iPhone first.')
                enqueue(db, now, 'phone', str(uuid4()), *validate_link(payload))
                reply = {'ok': True}
            elif action == 'inbox':
                reply = {'links': inbox(db, 'desktop')}
            elif action == 'dismiss':
                dismiss(db, 'desktop', identifier(payload))
                reply = {'ok': True}
            else:
                raise BadRequest('Unknown action.')
    except (ValueError, UnicodeError) as exc:
        reply = {'error': str(exc) if isinstance(exc, BadRequest) else 'Invalid message.'}
    data = json.dumps(reply, ensure_ascii=False).encode()
    sys.stdout.buffer.write(struct.pack('@I', len(data)) + data)


def main():
    # Gecko invokes the installed script with the manifest path and extension ID.
    if len(sys.argv) == 3 and sys.argv[2] == EXTENSION and sys.argv[1].endswith('.json'):
        return native_message()
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('serve').add_argument('--port', type=int, default=17896)
    pair = sub.add_parser('pair')
    pair.add_argument('origin')
    pair.add_argument('--qr', action='store_true')
    sub.add_parser('revoke')
    sub.add_parser('install-native').add_argument('--directory', type=Path)
    args = parser.parse_args()
    if args.action == 'serve':
        ThreadingHTTPServer(('127.0.0.1', args.port), Handler).serve_forever()
    elif args.action == 'pair':
        origin = args.origin.rstrip('/')
        if not TAILNET.fullmatch(origin):
            parser.error('Enter the HTTPS .ts.net origin printed by Tailscale Serve.')
        code = secrets.token_urlsafe(32)
        with database() as (db, now):
            db.execute("INSERT OR REPLACE INTO secrets VALUES('pair',?,?)", (digest(code), now + 300))
        payload = f'{origin}/#{code}'
        print(payload, flush=True)
        if args.qr:
            try:
                subprocess.run(['qrencode', '-t', 'ANSIUTF8'], input=payload.encode(), check=True)
            except (OSError, subprocess.CalledProcessError):
                print('QR unavailable; paste the printed pairing link instead.', file=sys.stderr)
    elif args.action == 'revoke':
        with database() as (db, _):
            db.execute('DELETE FROM secrets')
            db.execute('DELETE FROM links')
    elif args.action == 'install-native':
        directory = args.directory or Path.home() / '.mozilla/native-messaging-hosts'
        directory.mkdir(parents=True, exist_ok=True)
        target = directory / f'{HOST}.json'
        if target.exists():
            parser.error(f'Manifest already exists: {target}. Move it aside first if updating.')
        target.write_text(json.dumps(dict(name=HOST, description='Poyolu Send Tab',
            path=str(Path(__file__).resolve()), type='stdio', allowed_extensions=[EXTENSION]), indent=2) + '\n')
        print(target)


if __name__ == '__main__':
    main()
