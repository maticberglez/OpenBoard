"""Private OpenBoard preview relay. Only the local reverse proxy can reach this port."""
import hmac
import os
import secrets
import sqlite3
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

LIMIT = 64 * 1024 * 1024
DB = "boards.db"


class Relay(BaseHTTPRequestHandler):
    def setup(self):
        super().setup()
        self.connection.settimeout(25)

    def authorized(self):
        supplied = self.headers.get("Authorization", "").encode()
        if self.path != "/v2/board" or not hmac.compare_digest(supplied, self.server.authorization):
            self.send_error(403)
            return False
        return True

    def reply(self, status, tag=None, body=b""):
        self.send_response(status)
        self.send_header("Cache-Control", "no-store")
        if tag:
            self.send_header("ETag", tag)
        if status != 304:
            self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if body:
            self.wfile.write(body)

    def do_GET(self):
        if not self.authorized():
            return
        with sqlite3.connect(DB) as db:
            db.execute("BEGIN")
            parent = self.headers.get("If-None-Match")
            cursor = 0
            if parent:
                found = db.execute("SELECT id FROM versions WHERE tag=?", (parent,)).fetchone()
                if not found:
                    return self.reply(409)
                cursor = found[0]
            row = db.execute("SELECT tag,body FROM versions WHERE id>? ORDER BY id LIMIT 1", (cursor,)).fetchone()
            if not row:
                return self.reply(304, parent) if parent else self.reply(204)
        self.reply(200, row[0], row[1])

    def do_PUT(self):
        if not self.authorized():
            return
        try:
            size = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            return self.reply(400)
        if not 28 <= size <= LIMIT:
            return self.reply(413)
        body = self.rfile.read(size)
        if len(body) != size:
            return self.reply(400)
        with sqlite3.connect(DB) as db:
            db.execute("BEGIN IMMEDIATE")
            row = db.execute("SELECT tag FROM versions ORDER BY id DESC LIMIT 1").fetchone()
            if row:
                if self.headers.get("If-Match") != row[0]:
                    return self.reply(412)
            elif self.headers.get("If-None-Match") != "*":
                return self.reply(412)
            tag = '"' + secrets.token_hex(16) + '"'
            db.execute("INSERT INTO versions(tag,body) VALUES (?,?)", (tag, body))
        self.reply(200, tag)

    def log_message(self, *_):
        pass  # No request or board contents in logs.


if __name__ == "__main__":
    os.umask(0o077)
    token = Path("token").read_bytes().strip()
    if len(token) < 40:
        raise SystemExit("Missing relay credential")
    with sqlite3.connect(DB) as connection:
        connection.execute("CREATE TABLE IF NOT EXISTS versions(id INTEGER PRIMARY KEY, tag TEXT, body BLOB)")
    server = ThreadingHTTPServer(("127.0.0.1", int(os.environ.get("PORT", "8273"))), Relay)
    server.authorization = b"Bearer " + token
    server.serve_forever()
