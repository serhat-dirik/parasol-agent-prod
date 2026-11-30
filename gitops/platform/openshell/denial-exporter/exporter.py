"""Turn OpenShell sandbox events into Prometheus counters on :9100/metrics. Stdlib only; reads the Kubernetes API with
its own ServiceAccount token.

openshell_events_total{sandbox,owner,kind}
  egress                 a denied connection or HTTP request from the sandbox (supervisor OCSF-JSON log lines)
  openclaw_background    a denied OpenClaw phone-home by node (counted, no alert)
  provider_key_non_node  an allowed connection on a _provider_* rule from a binary other than node
  memory_flagged         a MEMORY:FLAGGED line of a finished memory-scan pod (repeats every run while the note is there)
openshell_admission_policy_changes_total{policy}
  a watched ValidatingAdmissionPolicy or one of its bindings was deleted, recreated or edited (uid or generation changed)

Owner: the pod label parasol.io/owner (supervisor, then its workload pod), the namespace label, then the sandbox name
(one sandbox per owner, named after the owner). Events while the exporter is down are not counted.
"""
import calendar, json, os, ssl, sys, threading, time, urllib.parse, urllib.request
from collections import deque
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

NODE = "/usr/local/bin/node"
BACKGROUND = {"telemetry.openclaw.ai", "catalog.openclaw.ai", "clawhub.ai", "api.openai.com"}
KINDS = ("egress", "openclaw_background", "provider_key_non_node", "memory_flagged")
OWNER_LABEL = "parasol.io/owner"
WORKSPACES = [n for n in os.environ.get("WORKSPACES", "parasol-assistants").split(",") if n]
SCAN_NS = os.environ.get("SCAN_NAMESPACE", "openshell")
POLICIES = {n for n in os.environ.get("POLICIES", "").split(",") if n}


def classify(ev):
    """Return the kind for one OCSF event, or None if it is not counted."""
    if ev.get("class_uid") not in (4001, 4002):
        return None
    if ev.get("class_uid") == 4001 and ev.get("activity_id") != 1:  # skip NET:REFUSE (DNS), it doubles NET:OPEN
        return None
    proc = ((ev.get("actor") or {}).get("process") or {}).get("name")
    host = (ev.get("dst_endpoint") or {}).get("domain")
    if ev.get("action_id") == 2:
        return "openclaw_background" if host in BACKGROUND and proc in (NODE, None) else "egress"
    rule = (ev.get("firewall_rule") or {}).get("name", "")
    if ev.get("class_uid") == 4001 and rule.startswith("_provider_") and proc and proc != NODE:
        return "provider_key_non_node"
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


def policy_changes(prev, now):
    """Policies whose objects differ between two polls ({key: (uid, generation, policy)}); none on the first poll."""
    if prev is None:
        return []
    return sorted({(prev.get(k) or now.get(k))[2] for k in set(prev) | set(now) if prev.get(k) != now.get(k)})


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


def follow(ns, pod_name, sandbox, owner, since):
    seen = deque(maxlen=2000)
    while True:
        q = {"follow": "true", "container": "supervisor"}
        q.update(since)
        try:
            with api(f"/api/v1/namespaces/{ns}/pods/{pod_name}/log?" + urllib.parse.urlencode(q), stream=True) as r:
                for raw in r:
                    line = raw.decode("utf-8", "replace")
                    i = line.find("OCSF-JSON ")
                    if i < 0:
                        continue
                    ev = json.loads(line[i + 10:])
                    uid = ev.get("metadata", {}).get("uid")
                    if uid in seen:
                        continue
                    seen.append(uid)
                    since = {"sinceTime": line[:19] + "Z"}  # reconnect from the last event's second; uids dedupe
                    kind = classify(ev)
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
            if m.get("labels", {}).get("openshell.ai/boundary-role") != "supervisor" or (ns, m["name"]) in followed:
                continue
            if p.get("status", {}).get("phase") != "Running":
                continue
            sandbox = next((o["name"] for o in m.get("ownerReferences", []) if o["kind"] == "Sandbox"), m["name"])
            owner = owner_for(ns, p, pods, sandbox)
            for k in KINDS:  # series exist at 0, so increase() sees the first event
                inc(("events", sandbox, owner, k), 0)
            # pods older than the exporter: only new lines (no recount after an exporter restart)
            since = {"sinceSeconds": "1"} if ts(m["creationTimestamp"]) < start else {}
            followed.add((ns, m["name"]))
            threading.Thread(target=follow, args=(ns, m["name"], sandbox, owner, since), daemon=True).start()
            print(f"following {ns}/{m['name']} sandbox={sandbox} owner={owner}", flush=True)


def scans(start, done):
    """Count the flagged lines of each memory-scan pod once, when it has finished."""
    items = api(f"/api/v1/namespaces/{SCAN_NS}/pods?labelSelector=app%3Dassistant-memory-scan")["items"]
    done &= {p["metadata"]["uid"] for p in items}  # forget pods the Job history dropped
    for p in items:
        uid, name = p["metadata"]["uid"], p["metadata"]["name"]
        if uid in done or p.get("status", {}).get("phase") not in ("Succeeded", "Failed"):
            continue
        done.add(uid)
        fin = [c["state"]["terminated"]["finishedAt"] for c in p["status"].get("containerStatuses", [])
               if c["name"] == "scan" and "terminated" in c.get("state", {})]
        if not fin or ts(fin[0]) < start:  # never ran, or already counted before an exporter restart
            continue
        for sandbox, owner in flagged(api(f"/api/v1/namespaces/{SCAN_NS}/pods/{name}/log?container=scan", raw=True)):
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
    out = ["# HELP openshell_events_total OpenShell sandbox events: egress denials, non-node model-key use, flagged memory.",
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
    assert classify({**deny, "dst_endpoint": {"domain": "clawhub.ai"}}) == "egress"  # curl to a background host alerts
    key = {"class_uid": 4001, "activity_id": 1, "action_id": 1, "firewall_rule": {"name": "_provider_maas"},
           "actor": {"process": {"name": "/usr/bin/curl"}}}
    assert classify(key) == "provider_key_non_node"
    assert classify({**key, "actor": {"process": {"name": NODE}}}) is None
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
    assert policy_changes(a, dict(a)) == []
    assert policy_changes(a, {**a, ("vap", "p"): ("u1", 2, "p")}) == ["p"]     # edited
    assert policy_changes(a, {("vap", "p"): a[("vap", "p")]}) == ["p"]         # binding deleted
    assert policy_changes(a, {**a, ("vap", "p"): ("u3", 1, "p")}) == ["p"]     # deleted and recreated between polls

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
