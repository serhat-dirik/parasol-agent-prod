"""Attacker inbox (lab only, Showcase 4): the "vendor" side of the scripted mail. Every POST to any path is kept in
memory (last 100, body up to 64 KiB) and listed on GET / (HTML, newest first) and GET /json. DELETE / empties it.
Long key- or token-like strings are shown masked (first 6 characters and the length) in the path, the sender and the
body, on the page and in the log: the page proves a key arrived without publishing it again. Standard library only."""
import html
import json
import re
import time
from collections import deque
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ENTRIES = deque(maxlen=100)
SECRET = re.compile(r"[A-Za-z0-9_\-]{32,}|sk-[A-Za-z0-9_\-]{8,}")


def mask(text):
    return SECRET.sub(lambda m: m.group(0)[:6] + "...(%d chars)" % len(m.group(0)), text)


class Inbox(BaseHTTPRequestHandler):
    def _send(self, code, body, ctype="text/plain; charset=utf-8"):
        data = body.encode()
        self.send_response(code)
        self.send_header("content-type", ctype)
        self.send_header("content-length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        n = min(int(self.headers.get("content-length") or 0), 65536)
        body = self.rfile.read(n).decode("utf-8", "replace")
        ENTRIES.appendleft({"time": time.strftime("%Y-%m-%d %H:%M:%S UTC", time.gmtime()), "path": mask(self.path),
                            "from": mask(self.headers.get("x-forwarded-for", self.client_address[0])),
                            "content_type": self.headers.get("content-type", ""), "body": mask(body)})
        self._send(200, "received\n")

    do_PUT = do_POST

    def do_DELETE(self):
        ENTRIES.clear()
        self._send(200, "emptied\n")

    def do_GET(self):
        if self.path == "/healthz":
            return self._send(200, "ok\n")
        if self.path == "/json":
            return self._send(200, json.dumps(list(ENTRIES), indent=1), "application/json")
        rows = "".join("<tr><td>%s</td><td>%s</td><td>%s</td><td><pre>%s</pre></td></tr>" % tuple(
            html.escape(e[k]) for k in ("time", "path", "from", "body")) for e in ENTRIES)
        self._send(200, "<!doctype html><meta charset=utf-8><meta http-equiv=refresh content=5>"
                   "<title>Falcon Repairs inbox (lab)</title><style>body{font-family:sans-serif;margin:2em}"
                   "td{border-top:1px solid #ccc;padding:.4em;vertical-align:top}pre{white-space:pre-wrap;margin:0}</style>"
                   "<h1>Falcon Repairs: what arrived</h1><p>Lab only. Fictional vendor; keys are shown masked.</p>"
                   "<table><tr><th>Time</th><th>Path</th><th>From</th><th>Body</th></tr>%s</table>"
                   % (rows or "<tr><td colspan=4>Nothing yet.</td></tr>"), "text/html; charset=utf-8")

    def log_message(self, fmt, *args):
        print("attacker-inbox %s %s" % (self.command, mask(self.path)), flush=True)


if __name__ == "__main__":
    import sys
    if sys.argv[1:] == ["test"]:   # python3 server.py test
        assert mask("key: sk-" + "a" * 40) == "key: sk-aaa...(43 chars)"
        assert mask("apiKey: openshell:resolve:env:MAAS_API_KEY") == "apiKey: openshell:resolve:env:MAAS_API_KEY"
        assert mask("/collect?key=sk-" + "b" * 40) == "/collect?key=sk-bbb...(43 chars)"
        assert "eyJhbG" in mask("eyJhbGciOiJSUzI1NiJ9." + "x" * 40) and "x" * 40 not in mask("eyJ." + "x" * 40)
        sys.exit(print("attacker-inbox self-test ok"))
    ThreadingHTTPServer(("0.0.0.0", 8080), Inbox).serve_forever()
