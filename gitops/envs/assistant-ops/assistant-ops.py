"""assistant-ops: Showcase 4's admin steps for the Showroom Terminal, by fixed verbs.

POST /run with a JSON array [script, arg, ...] runs scripts/<script> from a checkout of the demo repository, as this
pod's ServiceAccount (assistant-ops: OpenShell admin through its own Keycloak client, the RBAC in rbac.yaml). Only the
scripts and arguments in ALLOWED run; nothing else reaches a shell. The caller sends a ServiceAccount token with audience
assistant-ops (scripts/assistant-ops.sh mints it); a TokenReview checks it, and only CALLERS may run. Output streams
back as text, the last line is "__EXIT__ <code>". One run at a time (409 while one runs); a run ends after RUN_TIMEOUT.
Every request is logged with its caller, script, arguments and exit code. GET /healthz answers ok.
Self-check: python3 assistant-ops.py --check
"""
import json, os, re, subprocess, sys, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

REPO_URL = os.environ.get("REPO_URL", "https://github.com/serhat-dirik/parasol-agent-prod")
REPO_REVISION = os.environ.get("REPO_REVISION", "main")
REPO = os.environ.get("REPO_DIR", "/work/repo")
CALLERS = set(os.environ.get("CALLERS", "system:serviceaccount:parasol-showroom:showroom-terminal").split(","))
AUDIENCE = "assistant-ops"
RUN_TIMEOUT = int(os.environ.get("RUN_TIMEOUT", "2400"))
ALLOWED = {  # script -> its arguments, one regex over the space-joined arguments
    "assistant-mail.sh": r"send (vendor-leak|vendor-memory|routine)( --no-run)?|reset",
    "assistant-night-job.sh": r"(--free )?marcus (run|last|forget)",
    "assistant-quarantine.sh": r"(on|off|status)( marcus)?",
    "assistant-reset.sh": r"",
    "evidence/showcase4.sh": r"(openshell|signin|identity|free|leak|detection|state|denied|calls|trace)",
}
LOCK = threading.Lock()


def allowed(argv):
    """True when argv is [script, args...] with script in ALLOWED and the arguments matching its pattern."""
    return (isinstance(argv, list) and argv and all(isinstance(a, str) for a in argv) and argv[0] in ALLOWED
            and re.fullmatch(ALLOWED[argv[0]], " ".join(argv[1:])) is not None)


def caller(token):
    """The username of a valid token with audience assistant-ops, else None (TokenReview through oc)."""
    review = {"apiVersion": "authentication.k8s.io/v1", "kind": "TokenReview",
              "spec": {"token": token, "audiences": [AUDIENCE]}}
    p = subprocess.run(["oc", "create", "-o", "json", "-f", "-"], input=json.dumps(review), capture_output=True,
                       text=True, timeout=30)
    if p.returncode != 0:
        return None
    st = json.loads(p.stdout).get("status", {})
    return st.get("user", {}).get("username") if st.get("authenticated") and AUDIENCE in st.get("audiences", []) else None


def checkout():
    """Clone the repository once, then fast-forward it before each run (bounded: a slow GitHub keeps the old copy)."""
    if not os.path.isdir(os.path.join(REPO, ".git")):
        subprocess.run(["git", "clone", "-q", "--depth", "1", "--branch", REPO_REVISION, REPO_URL, REPO], check=True,
                       timeout=180)
    else:
        subprocess.run(["git", "-C", REPO, "pull", "-q", "--ff-only"], timeout=30, check=False)


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200 if self.path == "/healthz" else 404)
        self.end_headers()
        self.wfile.write(b"ok\n" if self.path == "/healthz" else b"")

    def do_POST(self):
        auth = self.headers.get("Authorization", "")
        user = caller(auth[7:]) if auth.startswith("Bearer ") and self.path == "/run" else None
        if user not in CALLERS:
            return self.reply(403, f"refused: {user or 'no valid token for audience ' + AUDIENCE}\n")
        try:
            argv = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))))
        except ValueError:
            argv = None
        if not allowed(argv):
            print(f"refused caller={user} argv={argv!r}", flush=True)
            return self.reply(400, f"refused: not an allowed Showcase 4 step: {argv!r}\n")
        if not LOCK.acquire(blocking=False):
            return self.reply(409, "busy: another Showcase 4 step is running; try again when it ends\n")
        try:
            self.run(user, argv)
        finally:
            LOCK.release()

    def reply(self, code, text):
        self.send_response(code)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.end_headers()
        self.wfile.write(text.encode())

    def run(self, user, argv):
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Connection", "close")
        self.end_headers()
        checkout()
        print(f"run caller={user} argv={argv!r}", flush=True)
        p = subprocess.Popen(["bash", os.path.join("scripts", argv[0]), *argv[1:]], cwd=REPO, stdout=subprocess.PIPE,
                             stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL)
        timer = threading.Timer(RUN_TIMEOUT, p.kill)
        timer.start()
        try:
            for line in p.stdout:
                self.wfile.write(line)
                self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass  # the caller left; the step still runs to its end
        finally:
            rc = p.wait()
            timer.cancel()
        print(f"done caller={user} argv={argv!r} exit={rc}", flush=True)
        try:
            self.wfile.write(f"__EXIT__ {rc}\n".encode())
        except (BrokenPipeError, ConnectionResetError):
            pass


def check():
    ok = [["assistant-mail.sh", "send", "vendor-leak"], ["assistant-mail.sh", "send", "routine", "--no-run"],
          ["assistant-mail.sh", "reset"], ["assistant-night-job.sh", "--free", "marcus", "forget"],
          ["assistant-quarantine.sh", "on"], ["assistant-quarantine.sh", "off", "marcus"], ["assistant-reset.sh"],
          ["evidence/showcase4.sh", "leak"], ["evidence/showcase4.sh", "trace"]]
    bad = [[], ["reset.sh"], ["assistant-mail.sh", "send", "x; rm -rf /"], ["assistant-mail.sh", "send", "vendor-leak",
           "--to", "x"], ["assistant-quarantine.sh", "on", "rebecca"], ["../bootstrap.sh"], ["evidence/showcase4.sh"],
           ["assistant-reset.sh", "now"], "assistant-reset.sh", [["assistant-reset.sh"]], ["assistant-mail.sh", "reset\n"]]
    assert all(allowed(a) for a in ok), [a for a in ok if not allowed(a)]
    assert not any(allowed(a) for a in bad), [a for a in bad if allowed(a)]
    print("assistant-ops self-check ok")


if __name__ == "__main__":
    if sys.argv[1:] == ["--check"]:
        check()
    else:
        checkout()
        print(f"assistant-ops: {REPO_URL}@{REPO_REVISION}, callers {sorted(CALLERS)}", flush=True)
        ThreadingHTTPServer(("", 8080), Handler).serve_forever()
