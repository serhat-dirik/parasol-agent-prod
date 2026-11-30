#!/usr/bin/env bash
# assistant-memory-scan.sh [<RFC 3339 time>] : wait (up to 6 minutes) for the first run of the secured assistants'
# memory scan (CronJob assistant-memory-scan in namespace openshell, every 2 minutes) whose pod was created after the
# given time (default: now), and print its result lines (MEMORY:SCAN / MEMORY:FLAGGED). There is no manual run:
# admission refuses a Job made by hand, so this waits for the next tick. Exit 1 when no run finished in time or the run
# failed. Used by scripts/assistant-mail.sh (after a vendor mail) and scripts/reset.sh (after the memory is removed).
set -euo pipefail
T="${1:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}"
pod="" phase=""
for i in $(seq 1 36); do
  pod="$(oc get pods -n openshell -l app=assistant-memory-scan -o json | jq -r --arg t "$T" \
    '[.items[] | select(.metadata.creationTimestamp >= $t)] | sort_by(.metadata.creationTimestamp) | first | .metadata.name // empty')"
  [ -z "$pod" ] || phase="$(oc get pod "$pod" -n openshell -o jsonpath='{.status.phase}')"
  case "$phase" in Succeeded|Failed) break ;; esac
  [ $((i % 3)) = 1 ] && echo "  waiting for the next memory scan ($((i * 10))s${pod:+, $pod $phase})"
  sleep 10
done
case "$phase" in Succeeded|Failed) ;; *) echo "  no memory scan finished within 6 minutes"; exit 1 ;; esac
echo "  memory scan $pod ($phase):"
oc logs "$pod" -n openshell -c scan | grep -E '^MEMORY:|^  FLAGGED' | sed 's/^/    /'
[ "$phase" = Succeeded ]
