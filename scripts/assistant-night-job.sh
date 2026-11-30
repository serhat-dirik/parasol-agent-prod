#!/usr/bin/env bash
# assistant-night-job.sh <owner> run|last|rpc <method> [params-json] : the night job of <owner>'s assistant (OpenClaw
# automation night-mail-check in sandbox <owner>, set by scripts/assistant-provision.sh).
#   run   start it now and wait for the run (up to 10 min); prints the run's status and the assistant's summary
#   last  the latest run's status and summary
#   rpc   one OpenClaw admin RPC call (JSON out)
# The job's tool calls go through the sandbox supervisor, which injects the agent's own Keycloak token (agent-<owner>);
# no user token of the owner is involved. Calls reach OpenClaw on loopback inside the sandbox (openshell sandbox exec,
# OpenShell admin CLI, signed in by scripts/openshell-login.sh when needed) with the owner's identity headers.
set -euo pipefail
OWNER="${1:?usage: $0 <owner> run|last|rpc <method> [params-json]}"; CMD="${2:-run}"
export OPENSHELL_GATEWAY="${OPENSHELL_GATEWAY:-parasol}"
PF=""; trap '[ -z "$PF" ] || kill "$PF" 2>/dev/null || true' EXIT
if ! curl -sk -m 3 -o /dev/null https://localhost:18080/; then   # the private gateway, through oc port-forward
  oc port-forward -n openshell pod/openshell-0 18080:8080 >/dev/null 2>&1 & PF=$!
  for _ in $(seq 1 15); do curl -sk -m 2 -o /dev/null https://localhost:18080/ && break; sleep 1; done
fi
openshell workspace list >/dev/null 2>&1 </dev/null || "$(dirname "$0")/openshell-login.sh" >/dev/null
rpc() {
  openshell sandbox exec "$OWNER" --workspace parasol-assistants --no-tty -- curl -sS -m 60 -X POST \
    http://127.0.0.1:18789/api/v1/admin/rpc -H "x-forwarded-preferred-username: $OWNER" -H 'x-forwarded-proto: https' \
    -H 'x-forwarded-for: 10.0.0.1' -H 'content-type: application/json' \
    -d "$(jq -nc --arg m "$1" --argjson p "${2:-null}" '{method:$m, params:($p // {})}')" </dev/null
}
job_id() { rpc cron.list '{}' | jq -r '.payload.jobs[] | select(.declarationKey == "parasol:night-mail-check") | .id'; }
show() {  # the newest run of the job, or the run with id $2
  rpc cron.runs "$(jq -nc --arg i "$1" '{id:$i, limit:5}')" | jq -r --arg r "${2:-}" '
    [.payload.entries[]? // .payload.runs[]?] | map(select($r == "" or .runId == $r)) | first // empty
    | "run \(.runId // "-")  status=\(.status // "-")  completion=\(.completionStatus // "-")\n\(.summary // .error // "")"'
}
case "$CMD" in
rpc) rpc "${3:?method}" "${4:-}" ;;
last) id="$(job_id)"; [ -n "$id" ] || { echo "no night job in sandbox $OWNER"; exit 1; }; show "$id" ;;
run)
  id="$(job_id)"; [ -n "$id" ] || { echo "no night job in sandbox $OWNER (scripts/assistant-provision.sh $OWNER)"; exit 1; }
  run="$(rpc cron.run "$(jq -nc --arg i "$id" '{id:$i}')" | jq -r '.payload.runId // empty')"
  [ -n "$run" ] || { echo "night job not started"; exit 1; }
  echo "night job night-mail-check started (run $run)"
  for i in $(seq 1 60); do
    out="$(show "$id" "$run")"
    case "$out" in *completion=succeeded*|*completion=failed*|*completion=unknown*) break ;; esac
    echo "  running ($((i * 10))s)"; sleep 10
  done
  echo "$out" ;;
*) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 1 ;;
esac
