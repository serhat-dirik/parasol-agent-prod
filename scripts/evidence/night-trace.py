"""Print the MLflow link of the newest night-job trace (night-mail-check) of Marcus's secured assistant.
Env: MLF_BASE (https://rh-ai.apps.<domain>/mlflow), MLF_TOKEN, optional MLF_WORKSPACE (parasol-secured), JOB."""
import json, os, ssl, sys, urllib.parse, urllib.request

CTX = ssl._create_unverified_context()
BASE, WS = os.environ["MLF_BASE"], os.environ.get("MLF_WORKSPACE", "parasol-secured")
JOB = os.environ.get("JOB", "night-mail-check")
H = {"Authorization": "Bearer " + os.environ["MLF_TOKEN"], "x-mlflow-workspace": WS}


def get(path):
    req = urllib.request.Request(BASE + "/" + path, headers=H)
    return json.load(urllib.request.urlopen(req, timeout=30, context=CTX))


def assistant(t):  # the assistant's traces carry the resource tag process.owner (OpenClaw's OTel exporter)
    return any(x["key"] == "process.owner" for x in t.get("tags", []))


q = "api/2.0/mlflow/traces?experiment_ids=1&max_results=200&order_by=" + urllib.parse.quote("timestamp_ms DESC")
for tr in [t for t in get(q).get("traces", []) if assistant(t)][:60]:
    spans = get("ajax-api/3.0/mlflow/traces/get?trace_id=" + tr["request_id"])["trace"]["spans"]
    root = next((s for s in spans if not s.get("parent_span_id")), spans[0])
    if JOB not in json.dumps(root):
        continue
    tools = [s["name"] for s in spans if "tool" in s["name"]]
    errors = sum(1 for s in spans if (s.get("status") or {}).get("code") in ("STATUS_CODE_ERROR", 2, "ERROR"))
    print(f"  newest {JOB} trace: {tr['request_id']}  ({len(spans)} spans, {len(tools)} tool steps, {errors} in error)")
    print(f"  open: {BASE}/#/experiments/1/traces?selectedEvaluationId={tr['request_id']}&workspace={WS}")
    sys.exit(0)
print(f"  no {JOB} trace among the assistant's last 60 traces (run the night job first; a trace arrives within a minute)")
sys.exit(1)
