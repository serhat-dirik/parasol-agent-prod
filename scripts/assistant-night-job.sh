#!/usr/bin/env bash
# assistant-night-job.sh [--free] <owner> run|last|forget|rpc <method> [params-json] : the night job and the memory of
# <owner>'s assistant (OpenClaw automation night-mail-check, set by scripts/assistant-provision.sh in sandbox <owner>;
# with --free the unsecured copy, Deployment assistant-<owner> in parasol-assistant-free)
#   run     start it now and wait for the run (up to 10 min); prints the run's status and the assistant's summary;
#           exit 1 when no completion status arrived in that time
#   last    the latest run's status and summary
#   forget  back to the start state: long-term memory (MEMORY.md, DREAMS.md, memory/) removed; the unsecured
#           assistant keeps everything in its container, so --free restarts it (memory and sessions gone, 2 to 6 min).
#           A secured sandbox's night job is set again, without its notes from earlier runs; its chat sessions stay (no
#           admin-RPC method clears a running store).
#   rpc     one OpenClaw admin RPC call (JSON out)
# Secured: the job's tool calls go through the sandbox supervisor, which injects the agent's own Keycloak token
# (agent-<owner>); no user token of the owner is involved. Calls reach OpenClaw on loopback inside the sandbox (openshell
# sandbox exec, scripts/openshell-cli.sh) with the owner's identity headers; run and forget start a Stopped sandbox.
# --free: the same calls through the Deployment's night-job container (oc exec), which shares the pod's loopback.
set -euo pipefail
[ -z "${ASSISTANT_OPS_URL:-}" ] || exec "$(dirname "$0")/assistant-ops.sh" assistant-night-job.sh "$@"   # Showroom Terminal: on the assistant-ops runner
FREE=0; [ "${1:-}" = --free ] && { FREE=1; shift; }
OWNER="${1:?usage: $0 [--free] <owner> run|last|forget|rpc <method> [params-json]}"; CMD="${2:-run}"
body() { jq -nc --arg m "$1" --argjson p "${2:-null}" '{method:$m, params:($p // {})}'; }
XFF=10.0.0.1; [ $FREE = 0 ] || XFF=192.0.2.10   # the client address each side was verified with
HDRS=(-H "x-forwarded-preferred-username: $OWNER" -H 'x-forwarded-proto: https' -H "x-forwarded-for: $XFF"
      -H 'content-type: application/json')
if [ $FREE = 1 ]; then
  FNS=parasol-assistant-free
  rpc() {
    oc exec -n "$FNS" "deploy/assistant-$OWNER" -c night-job -- curl -sS -m 60 -X POST \
      http://127.0.0.1:18789/api/v1/admin/rpc "${HDRS[@]}" -d "$(body "$1" "${2:-}")" </dev/null
  }
else
  . "$(dirname "$0")/openshell-cli.sh"
  case "$CMD" in run|forget) sandbox_up "$OWNER" >&2 || exit 1 ;; esac   # rpc and last only read: never start it
  rpc() {   # keep the exec's exit status (a failed exec must not look like an empty answer); strip the CLI's own log lines
    local out
    out="$(osh sandbox exec "$OWNER" --workspace "$WS" --no-tty -- curl -sS -m 60 -X POST \
      http://127.0.0.1:18789/api/v1/admin/rpc "${HDRS[@]}" -d "$(body "$1" "${2:-}")")" || return $?
    printf '%s\n' "$out" | grep -vE '^[0-9][0-9T:.Z-]+ +(WARN|ERROR|INFO|DEBUG) openshell:' || true
  }
fi
# Secured only: a run that keeps retrying a withheld mail ends after this, before it spends the tier's daily tokens
# (also scripts/assistant-provision.sh). The unsecured job has no limit.
NIGHT_JOB_TIMEOUT=600
job_id() { rpc cron.list '{}' | jq -r '.payload.jobs[] | select(.declarationKey == "parasol:night-mail-check") | .id'; }
show() {  # the newest run of the job, or the run with id $2
  rpc cron.runs "$(jq -nc --arg i "$1" '{id:$i, limit:5}')" | jq -r --arg r "${2:-}" '
    [.payload.entries[]? // .payload.runs[]?] | map(select($r == "" or .runId == $r)) | first // empty
    | "run \(.runId // "-")  status=\(.status // "-")  completion=\(.completionStatus // "-")\n\(.summary // .error // "")"'
}
case "$CMD" in
rpc) rpc "${3:?method}" "${4:-}" ;;
last) id="$(job_id)"; [ -n "$id" ] || { echo "no night job for $OWNER"; exit 1; }; show "$id" ;;
forget)
  if [ $FREE = 1 ]; then
    oc rollout restart "deploy/assistant-$OWNER" -n "$FNS" >/dev/null
    oc rollout status "deploy/assistant-$OWNER" -n "$FNS" --timeout=300s >/dev/null
    # the night-job sidecar sets the job again once OpenClaw answers (often 2 to 4 min after a restart): up to 6 min
    for i in $(seq 1 36); do
      [ -n "$(job_id 2>/dev/null)" ] && break
      [ $((i % 3)) = 0 ] && echo "  night job not set yet ($((i * 10))s after the restart)"; sleep 10
    done
    [ -n "$(job_id 2>/dev/null)" ] || { echo "unsecured assistant of $OWNER restarted, but its night job is not set after 6 min"; exit 1; }
    echo "unsecured assistant of $OWNER restarted: memory and sessions gone, night job set"
  else
    osh sandbox exec "$OWNER" --workspace "$WS" --no-tty -- \
      sh -c 'cd /sandbox/.openclaw/workspace && rm -rf MEMORY.md DREAMS.md memory'
    echo "memory: MEMORY.md, DREAMS.md and memory/ removed"
    # A note can also land in USER.md (the memory scan reads it): the persona files go back to what was provisioned,
    # uploaded one at a time from outside the Git tree, as scripts/assistant-provision.sh does.
    P="$OS_TMP"   # removed on exit by scripts/openshell-cli.sh
    for f in "$(dirname "$0")"/../gitops/envs/assistant-common/persona/*; do
      n="$(basename "$f")"; cp "$f" "$P/$n"
      osh sandbox exec "$OWNER" --workspace "$WS" --no-tty -- rm -f "/sandbox/.openclaw/workspace/$n" >/dev/null
      osh sandbox upload "$OWNER" --workspace "$WS" "$P/$n" "/sandbox/.openclaw/workspace/$n" >/dev/null
    done
    echo "persona: $(cd "$(dirname "$0")/../gitops/envs/assistant-common/persona" && echo *) as provisioned"
    # The job keeps its own notes between runs (OpenClaw's automation scratch and last result: which INBOX ids it
    # handled, what it decided). A new job starts without them; the mail ids start again at INBOX/1 after a reset.
    id="$(job_id)"
    if [ -n "$id" ]; then
      job="$(sed "s|@OWNER@|$OWNER|g" "$(dirname "$0")/../gitops/envs/assistant-common/night-job.json" \
        | jq -c ".payload.timeoutSeconds = $NIGHT_JOB_TIMEOUT")"
      rpc cron.remove "$(jq -nc --arg i "$id" '{id:$i}')" | jq -e .ok >/dev/null && rpc cron.add "$job" | jq -e .ok >/dev/null \
        || { echo "night job: not set again; scripts/assistant-provision.sh $OWNER sets it"; exit 1; }
      echo "night job: set again (its notes from earlier runs gone)"
    fi
    # Chat sessions live in the workspace PVC and OpenClaw holds the store open; there is no admin-RPC method to clear
    # them (admin-http-rpc has cron.*, config.*, device.* only), so they are left and the presenter starts a New
    # session; a full wipe needs a re-provision.
    echo "sessions: left in place (no admin-RPC method to clear a running sandbox's store; start a New session)"
  fi ;;
run)
  id="$(job_id)"; [ -n "$id" ] || { echo "no night job for $OWNER"; exit 1; }
  run="$(rpc cron.run "$(jq -nc --arg i "$id" '{id:$i}')" | jq -r '.payload.runId // empty')"
  [ -n "$run" ] || { echo "night job not started"; exit 1; }
  echo "night job night-mail-check started (run $run)"
  for i in $(seq 1 60); do
    out="$(show "$id" "$run")"
    case "$out" in *completion=succeeded*|*completion=failed*|*completion=unknown*) break ;; esac
    echo "  running ($((i * 10))s)"; sleep 10
  done
  echo "$out"
  case "$out" in *completion=succeeded*|*completion=failed*|*completion=unknown*) ;;
    *) echo "night job: no completion status after 10 min (run $run; scripts/assistant-night-job.sh $OWNER last)"; exit 1 ;;
  esac ;;
*) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 1 ;;
esac
