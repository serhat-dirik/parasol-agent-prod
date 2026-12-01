#!/usr/bin/env bash
# assistant-ops.sh <script> [args] : run one Showcase 4 step on the assistant-ops runner (gitops/envs/assistant-ops)
# and stream its output; exits with the step's exit code. The Showroom Terminal sets ASSISTANT_OPS_URL, and the Showcase
# 4 scripts (assistant-mail.sh, assistant-night-job.sh, assistant-quarantine.sh, assistant-reset.sh,
# evidence/showcase4.sh) hand themselves to it there: the Terminal has none of their rights, the runner has them, and it
# runs only its fixed list of steps. The caller's identity is a 10-minute token of its own ServiceAccount with audience
# assistant-ops (the runner checks it with a TokenReview). Without ASSISTANT_OPS_URL (an administrator's workstation)
# the scripts run locally, as before.
set -euo pipefail
: "${ASSISTANT_OPS_URL:?ASSISTANT_OPS_URL not set: run the script itself}"
me="$(oc whoami)"
case "$me" in
  system:serviceaccount:*:*) ns="${me#system:serviceaccount:}"; sa="${ns#*:}"; ns="${ns%%:*}" ;;
  *) echo "assistant-ops.sh: oc is signed in as $me, not a ServiceAccount: unset ASSISTANT_OPS_URL and run the script itself" >&2; exit 1 ;;
esac
tok="$(oc create token "$sa" -n "$ns" --audience=assistant-ops --duration=10m)"
rc=1
while IFS= read -r line; do
  case "$line" in
    "__EXIT__ "*) rc="${line#__EXIT__ }" ;;
    *) printf '%s\n' "$line" ;;
  esac
done < <(curl -sS -N --max-time 2700 -H @<(printf 'Authorization: Bearer %s\n' "$tok") \
           -H 'Content-Type: application/json' --data "$(jq -cn '$ARGS.positional' --args "$@")" "$ASSISTANT_OPS_URL/run")
exit "$rc"
