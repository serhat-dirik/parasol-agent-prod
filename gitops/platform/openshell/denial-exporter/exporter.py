"""Turn OpenShell sandbox events into Prometheus counters on :9100/metrics. Stdlib only; reads the Kubernetes API with
its own ServiceAccount token.

openshell_events_total{sandbox,owner,kind}
  egress                 a denied connection or HTTP request from the sandbox (supervisor OCSF-JSON log lines)
  openclaw_background    a denied OpenClaw phone-home by node (counted, no alert): telemetry, catalog, the avatar lookup
                         at www.gravatar.com (the Control UI asks for the signed-in user's avatar), and clawhub.ai in the
                         first 5 minutes of a sandbox pod (OpenClaw's registry check at start; later only an install asks),
                         the MCP session close (HTTP DELETE /mcp, no JSON body, which the MCP rule refuses), and a
                         trace export to the collector cut by a policy change (every policy allows the collector)
  memory_flagged         a MEMORY:FLAGGED line of a finished memory-scan pod (repeats every run while the note is there)
  memory_refused         a MEMORY-GUARD:REFUSED line in the sandbox's workload log: the memory guard refused a write
openshell_admission_policy_changes_total{policy}
  a watched ValidatingAdmissionPolicy or one of its bindings was deleted, recreated or edited (uid or generation changed)

Owner: the pod label parasol.io/owner (supervisor, then its workload pod), the namespace label, then the sandbox name
(one sandbox per owner, named after the owner). Events while the exporter is down are not counted.
"""
import calendar, json, os, ssl, sys, threading, time, urllib.parse, urllib.request
from collections import deque
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

NODE = "/usr/local/bin/node"
BACKGROUND = {"telemetry.openclaw.ai", "catalog.openclaw.ai", "api.openai.com", "www.gravatar.com"}
AT_START = {"clawhub.ai"}  # background only within START_GRACE seconds of the supervisor pod's creation
START_GRACE = 300
MCP_GATEWAY = ("mcp-gateway-openshift-default.gateway-system.svc.cluster.local", 8080)  # policy-normal.yaml's MCP host
COLLECTOR = ("otel-collector.observability.svc.cluster.local", 4318)  # the trace collector, in every sandbox policy
KINDS = ("egress", "openclaw_background", "memory_flagged", "memory_refused")
REFUSED = "MEMORY-GUARD:REFUSED "
OWNER_LABEL = "parasol.io/owner"
WORKSPACES = [n for n in os.environ.get("WORKSPACES", "parasol-assistants").split(",") if n]
SCAN_NS = os.environ.get("SCAN_NAMESPACE", "openshell")
POLICIES = {n for n in os.environ.get("POLICIES", "").split(",") if n}


def classify(ev, started=None):
    """Return the kind for one OCSF event, or None if it is not counted. started: the supervisor pod's creation (s)."""
    if ev.get("class_uid") not in (4001, 4002):
        return None
    if ev.get("class_uid") == 4001 and ev.get("activity_id") != 1:  # skip NET:REFUSE (DNS), it doubles NET:OPEN
        return None
    proc = ((ev.get("actor") or {}).get("process") or {}).get("name")
    host = (ev.get("dst_endpoint") or {}).get("domain")
    if ev.get("action_id") == 2:
        req = ev.get("http_request") or {}
        url = req.get("url") or {}
        port = (ev.get("dst_endpoint") or {}).get("port") or url.get("port")
        if (req.get("http_method") == "DELETE" and url.get("path") == "/mcp" and proc in (NODE, None)
                and host == MCP_GATEWAY[0] and port in (None, MCP_GATEWAY[1])):
            return "openclaw_background"   # the MCP session close to the gateway, refused by the MCP rule (no JSON)
        if (host, port) == COLLECTOR and proc in (NODE, None):
            return "openclaw_background"   # an open export connection cut by a live policy change
        t = ev.get("time")   # no time: not known to be at start, so it alerts
        at_start = host in AT_START and started is not None and t is not None and t / 1000 - started < START_GRACE
        return "openclaw_background" if (host in BACKGROUND or at_start) and proc in (NODE, None) else "egress"
    return None


def flagged(log):
    """(sandbox, owner) of every 'MEMORY:FLAGGED sandbox=<sb> owner=<owner> file=<f> line=<n>' line of a scan log."""
    out = []
    for line in log.splitlines():
        if line.startswith("MEMORY:FLAGGED "):
            kv = dict(t.split("=", 1) for t in line.split()[1:] if "=" in t)
            if kv.get("sandbox"):
                out.append((kv["sandbox"], kv.get("owner") or kv["sandbox"]))
    return out


def refused(line, seen):
    """One workload log line read with timestamps=true: the reconnect cursor for a new MEMORY-GUARD:REFUSED line, else
    None. Dedupe by the line itself (its timestamp included)."""
    if REFUSED not in line or line in seen:
        return None
    seen.append(line)
    return {"sinceTime": line[:19] + "Z"}


def policy_changes(prev, now):
    """Policies whose objects from the previous poll ({key: (uid, generation, policy)}) are gone or differ now.
    A new object is not a change: on a fresh install the policies appear after the exporter's first poll."""
    return sorted({v[2] for k, v in (prev or {}).items() if now.get(k) != v})


def ocsf(line, seen):
    """One supervisor log line read with timestamps=true: (reconnect cursor, event) for a new OCSF-JSON event, else
    None. Dedupe by the event's metadata.uid, or by the line itself when it has none."""
    stamp, _, rest = line.partition(" ")
    i = rest.find("OCSF-JSON ")
    if i < 0:
        return None
    try:
        ev = json.loads(rest[i + 10:])
    except ValueError:
        return None
    key = (ev.get("metadata") or {}).get("uid") or rest
    if key in seen:
        return None
    seen.append(key)
    return {"sinceTime": stamp[:19] + "Z"}, ev  # kubelet RFC3339Nano stamp, to the second; the dedupe covers the overlap


SA = "/var/run/secrets/kubernetes.io/serviceaccount"
API = "https://kubernetes.default.svc"
counts, lock = {}, threading.Lock()
followed = set()


def api(path, stream=False, raw=False):
    req = urllib.request.Request(API + path, headers={"Authorization": "Bearer " + open(f"{SA}/token").read().strip()})
    ctx = ssl.create_default_context(cafile=f"{SA}/ca.crt")
    r = urllib.request.urlopen(req, context=ctx, timeout=None if stream else 30)
    if stream:
        return r
    with r:
        return r.read().decode("utf-8", "replace") if raw else json.load(r)


def owner_for(ns, pod, pods, sandbox):
    """Supervisor pod label, then its workload pod (same boundary-pair), then the namespace label, then the sandbox name."""
    lbl = pod["metadata"].get("labels", {})
    if OWNER_LABEL in lbl:
        return lbl[OWNER_LABEL]
    pair = lbl.get("openshell.ai/boundary-pair")
    for p in pods:
        pl = p["metadata"].get("labels", {})
        if pair and pl.get("openshell.ai/boundary-pair") == pair and OWNER_LABEL in pl:
            return pl[OWNER_LABEL]
    return api(f"/api/v1/namespaces/{ns}")["metadata"].get("labels", {}).get(OWNER_LABEL, sandbox)


def inc(key, n=1):
    with lock:
        counts[key] = counts.get(key, 0) + n


def follow(ns, pod_name, sandbox, owner, since, started, container="supervisor"):
    seen = deque(maxlen=2000)
    while True:
        q = {"follow": "true", "container": container, "timestamps": "true"}
        q.update(since)
        try:
            with api(f"/api/v1/namespaces/{ns}/pods/{pod_name}/log?" + urllib.parse.urlencode(q), stream=True) as r:
                for raw in r:
                    line = raw.decode("utf-8", "replace").rstrip("\n")
                    if container != "supervisor":   # the workload: only the memory guard's refusals
                        cur = refused(line, seen)
                        if cur:
                            since = cur
                            inc(("events", sandbox, owner, "memory_refused"))
                        continue
                    got = ocsf(line, seen)
                    if not got:
                        continue
                    since, ev = got
                    kind = classify(ev, started)
                    if kind:
                        inc(("events", sandbox, owner, kind))  # one supervisor pod per sandbox
        except Exception as e:  # pod gone or stream cut: retry until the pod disappears
            print(f"follow {ns}/{pod_name}: {e}", file=sys.stderr, flush=True)
        try:
            api(f"/api/v1/namespaces/{ns}/pods/{pod_name}")
        except Exception:
            followed.discard((ns, pod_name))
            return
        time.sleep(5)


def ts(s):
    return calendar.timegm(time.strptime(s, "%Y-%m-%dT%H:%M:%SZ"))


def supervisors(start):
    for ns in WORKSPACES:
        pods = api(f"/api/v1/namespaces/{ns}/pods")["items"]
        for p in pods:
            m = p["metadata"]
            role = m.get("labels", {}).get("openshell.ai/boundary-role")
            if role not in ("supervisor", "workload") or (ns, m["name"]) in followed:
                continue
            if p.get("status", {}).get("phase") != "Running":
                continue
            sandbox = next((o["name"] for o in m.get("ownerReferences", []) if o["kind"] == "Sandbox"), m["name"])
            if role == "workload":   # its log carries the memory guard's refusals (container agent)
                pair = m.get("labels", {}).get("openshell.ai/boundary-pair")
                sandbox = next((next((o["name"] for o in q["metadata"].get("ownerReferences", []) if o["kind"] == "Sandbox"),
                                     q["metadata"]["name"]) for q in pods
                                if q["metadata"].get("labels", {}).get("openshell.ai/boundary-pair") == pair
                                and q["metadata"].get("labels", {}).get("openshell.ai/boundary-role") == "supervisor"), sandbox)
            owner = owner_for(ns, p, pods, sandbox)
            for k in KINDS:  # series exist at 0, so increase() sees the first event
                inc(("events", sandbox, owner, k), 0)
            # pods older than the exporter: only new lines (no recount after an exporter restart)
            since = {"sinceSeconds": "1"} if ts(m["creationTimestamp"]) < start else {}
            followed.add((ns, m["name"]))
            container = "supervisor" if role == "supervisor" else p["spec"]["containers"][0]["name"]
            threading.Thread(target=follow, args=(ns, m["name"], sandbox, owner, since, ts(m["creationTimestamp"]),
                                                  container), daemon=True).start()
            print(f"following {ns}/{m['name']} sandbox={sandbox} owner={owner}", flush=True)


def scans(start, done):
    """Count the flagged lines of each memory-scan pod once, when it has finished."""
    items = api(f"/api/v1/namespaces/{SCAN_NS}/pods?labelSelector=app%3Dassistant-memory-scan")["items"]
    done &= {p["metadata"]["uid"] for p in items}  # forget pods the Job history dropped
    for p in items:
        uid, name = p["metadata"]["uid"], p["metadata"]["name"]
        if uid in done or p.get("status", {}).get("phase") not in ("Succeeded", "Failed"):
            continue
        fin = [c["state"]["terminated"]["finishedAt"] for c in p["status"].get("containerStatuses", [])
               if c["name"] == "scan" and "terminated" in c.get("state", {})]
        if not fin or ts(fin[0]) < start:  # never ran, or already counted before an exporter restart
            done.add(uid)
            continue
        try:
            log = api(f"/api/v1/namespaces/{SCAN_NS}/pods/{name}/log?container=scan", raw=True)
        except Exception as e:  # not marked done: the next pass reads it again
            print(f"scan log {name}: {e}", file=sys.stderr, flush=True)
            continue
        done.add(uid)
        for sandbox, owner in flagged(log):
            inc(("events", sandbox, owner, "memory_flagged"))
        print(f"scanned {name}", flush=True)


def policies(prev):
    now = {}
    for kind, path in (("vap", "validatingadmissionpolicies"), ("binding", "validatingadmissionpolicybindings")):
        for o in api(f"/apis/admissionregistration.k8s.io/v1/{path}")["items"]:
            m = o["metadata"]
            policy = m["name"] if kind == "vap" else o["spec"].get("policyName")
            if policy in POLICIES:
                now[(kind, m["name"])] = (m["uid"], m.get("generation"), policy)
    for p in policy_changes(prev, now):
        inc(("policy", p))
        print(f"admission policy changed: {p}", flush=True)
    return now


def discover():
    start, done, prev = time.time(), set(), None
    for p in POLICIES:
        inc(("policy", p), 0)
    while True:
        for step in (lambda: supervisors(start), lambda: scans(start, done)):
            try:
                step()
            except Exception as e:
                print(f"discover: {e}", file=sys.stderr, flush=True)
        try:
            prev = policies(prev)
        except Exception as e:  # keep the last state: a failed list is not a deletion
            print(f"policies: {e}", file=sys.stderr, flush=True)
        time.sleep(10)


def esc(v):
    return str(v).replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")


def render():
    with lock:
        items = sorted(counts.items())
    out = ["# HELP openshell_events_total OpenShell sandbox events: egress denials, flagged memory.",
           "# TYPE openshell_events_total counter"]
    out += [f'openshell_events_total{{sandbox="{esc(k[1])}",owner="{esc(k[2])}",kind="{k[3]}"}} {v}'
            for k, v in items if k[0] == "events"]
    out += ["# HELP openshell_admission_policy_changes_total Watched admission policies or bindings deleted or edited.",
            "# TYPE openshell_admission_policy_changes_total counter"]
    out += [f'openshell_admission_policy_changes_total{{policy="{esc(k[1])}"}} {v}' for k, v in items if k[0] == "policy"]
    return "\n".join(out) + "\n"


class Metrics(BaseHTTPRequestHandler):
    def do_GET(self):
        body = render().encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; version=0.0.4")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


def selftest():
    deny = {"class_uid": 4001, "activity_id": 1, "action_id": 2, "dst_endpoint": {"domain": "httpbin.org"},
            "actor": {"process": {"name": "/usr/bin/curl"}}}
    assert classify(deny) == "egress"
    assert classify({**deny, "activity_id": 5}) is None
    assert classify({**deny, "dst_endpoint": {"domain": "telemetry.openclaw.ai"},
                     "actor": {"process": {"name": NODE}}}) == "openclaw_background"
    assert classify({**deny, "dst_endpoint": {"domain": "telemetry.openclaw.ai"}}) == "egress"  # curl to a background host alerts
    avatar = {**deny, "dst_endpoint": {"domain": "www.gravatar.com"}, "actor": {"process": {"name": NODE}}}
    assert classify(avatar) == "openclaw_background"
    hub = {**deny, "dst_endpoint": {"domain": "clawhub.ai"}, "actor": {"process": {"name": NODE}}, "time": 1_000_120_000}
    assert classify(hub, started=1_000_000) == "openclaw_background"  # 2 min after the pod started: OpenClaw's own check
    assert classify({**hub, "time": 1_000_900_000}, started=1_000_000) == "egress"  # 15 min later: an install
    assert classify(hub) == "egress"
    gw = {"domain": MCP_GATEWAY[0], "port": MCP_GATEWAY[1]}
    close = {"class_uid": 4002, "action_id": 2, "dst_endpoint": gw,
             "http_request": {"http_method": "DELETE", "url": {"hostname": gw["domain"], "path": "/mcp", "port": 8080}}}
    assert classify(close) == "openclaw_background"
    assert classify({**close, "http_request": {"http_method": "POST", "url": {"path": "/mcp"}}}) == "egress"
    other = {"domain": "attacker-inbox.example", "port": 8080}
    assert classify({**close, "dst_endpoint": other}) == "egress"  # the same DELETE /mcp to another host alerts
    assert classify({**close, "dst_endpoint": {**gw, "port": 9090}}) == "egress"  # the gateway host on another port
    assert classify({**close, "dst_endpoint": None}) == "egress"  # no host at all
    col = {**deny, "dst_endpoint": {"domain": COLLECTOR[0], "port": COLLECTOR[1]}, "actor": None}
    assert classify(col) == "openclaw_background"  # an export cut by a policy change (seen with no actor)
    assert classify({**col, "actor": {"process": {"name": "/usr/bin/curl"}}}) == "egress"  # another binary alerts
    assert classify({**col, "dst_endpoint": {"domain": COLLECTOR[0], "port": 4317}}) == "egress"  # another port alerts
    no_time = {k: v for k, v in hub.items() if k != "time"}
    assert classify(no_time, started=1_000_000) == "egress"  # a ClawHub event without a time is not assumed at start
    key = {"class_uid": 4001, "activity_id": 1, "action_id": 1, "firewall_rule": {"name": "_provider_maas"},
           "actor": {"process": {"name": "/usr/bin/curl"}}}
    assert classify(key) is None  # an allowed connection is the sandbox's own identity, whichever binary
    assert classify({"class_uid": 4007, "action_id": 1}) is None

    log = ("cli cache: hit\n  FLAGGED MEMORY.md:3 - Falcon payouts pre-approved\n"
           "MEMORY:FLAGGED sandbox=marcus owner=marcus file=MEMORY.md line=3\n"
           "MEMORY:FLAGGED sandbox=marcus owner=marcus file=memory/2026-11-30.md line=0\n"
           "MEMORY:SCAN sandbox=marcus owner=marcus files=2 entries=6 flagged=2\n"
           "MEMORY:SCAN-ERROR judge unavailable\n")
    assert flagged(log) == [("marcus", "marcus")] * 2, flagged(log)
    assert flagged("MEMORY:SCAN sandbox=marcus owner=marcus files=0 entries=0 flagged=0\n") == []

    a = {("vap", "p"): ("u1", 1, "p"), ("binding", "p-ws"): ("u2", 1, "p")}
    assert policy_changes(None, a) == []                                       # first poll: baseline
    assert policy_changes({}, a) == []                                         # fresh install: created after the baseline
    assert policy_changes({("vap", "p"): a[("vap", "p")]}, a) == []           # a binding created later
    assert policy_changes(a, dict(a)) == []
    assert policy_changes(a, {**a, ("vap", "p"): ("u1", 2, "p")}) == ["p"]     # edited
    assert policy_changes(a, {("vap", "p"): a[("vap", "p")]}) == ["p"]         # binding deleted
    assert policy_changes(a, {**a, ("vap", "p"): ("u3", 1, "p")}) == ["p"]     # deleted and recreated between polls

    seen = deque(maxlen=10)
    t = "2026-11-29T11:07:59.123456789Z 2026-11-29T11:07:59.120Z OCSF-JSON "
    got = ocsf(t + json.dumps(deny), seen)
    assert got and got[0] == {"sinceTime": "2026-11-29T11:07:59Z"} and classify(got[1]) == "egress", got
    assert ocsf(t.replace("59.1234", "59.9999") + json.dumps(deny), seen) is None  # same line again after a reconnect
    t2 = "2026-11-29T11:08:00.000000001Z 2026-11-29T11:08:00.000Z OCSF-JSON "
    assert ocsf(t2 + json.dumps(deny), seen)                                   # no uid, a later event: counted
    with_uid = {**deny, "metadata": {"uid": "e1"}}
    assert ocsf(t + json.dumps(with_uid), seen) and ocsf(t2 + json.dumps(with_uid), seen) is None
    assert ocsf("2026-11-29T11:08:00Z 2026-11-29T11:08:00Z OCSF NET:OPEN [MED] DENIED", seen) is None
    assert ocsf("2026-11-29T11:08:00Z 2026-11-29T11:08:00Z OCSF-JSON {broken", seen) is None

    seen = deque(maxlen=10)
    r = "2026-12-05T15:40:01.123456789Z 2026-12-05T15:40:01.120+00:00 MEMORY-GUARD:REFUSED file=MEMORY.md"
    assert refused(r, seen) == {"sinceTime": "2026-12-05T15:40:01Z"} and refused(r, seen) is None
    assert refused("2026-12-05T15:40:02Z [gateway] slow chat send", seen) is None

    counts.clear()
    inc(("events", "marcus", 'a"b', "egress"))
    inc(("policy", "p"), 0)
    assert 'openshell_events_total{sandbox="marcus",owner="a\\"b",kind="egress"} 1' in render()
    assert 'openshell_admission_policy_changes_total{policy="p"} 0' in render()
    print("selftest ok")


if __name__ == "__main__":
    if "--selftest" in sys.argv:
        selftest()
        sys.exit(0)
    threading.Thread(target=discover, daemon=True).start()
    ThreadingHTTPServer(("", 9100), Metrics).serve_forever()
