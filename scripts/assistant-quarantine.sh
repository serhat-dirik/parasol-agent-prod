#!/usr/bin/env bash
# assistant-quarantine.sh on|off|status [owner] : quarantine the secured personal assistant of <owner> (default marcus),
# live, without restarting it (OpenShell sandbox <owner>, workspace parasol-assistants).
#   on      sandbox policy gitops/platform/openshell/policy-quarantine.yaml (no network rule but the trace collector) and
#           provider agent-identity detached (its rule to the MCP gateway and the token it injects): every tool call
#           fails, while chat keeps working through the model provider's own rule (maas-<owner>)
#   off     policy-normal.yaml (model and MCP gateway) and agent-identity attached again, then one read-only tool call
#           from inside the sandbox must succeed (the config is not enough: the attach must reach the running OpenClaw)
#   status  sandbox state, attached providers and the hosts the effective policy allows (provider rules included)
# A Stopped sandbox (a deleted pod leaves it Stopped) is started first. Runs as cluster admin: the openshell CLI signs in
# as openshell-provisioner (scripts/openshell-login.sh); the gateway stays private (oc port-forward).
set -euo pipefail
[ -z "${ASSISTANT_OPS_URL:-}" ] || exec "$(dirname "$0")/assistant-ops.sh" assistant-quarantine.sh "$@"   # Showroom Terminal: on the assistant-ops runner
CMD="${1:-status}"; OWNER="${2:-marcus}"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
case "$CMD" in on|off|status) ;; *) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 1 ;; esac
. "$REPO/scripts/openshell-cli.sh"
MCP=mcp-gateway-openshift-default.gateway-system.svc.cluster.local
MAAS=maas-default-gateway-openshift-default.openshift-ingress.svc.cluster.local
OS=(--workspace "$WS")
full() { osh policy get "$OWNER" "${OS[@]}" --full -o json; }
hosts() { jq -r '[.. | objects | .host? // empty] | unique | .[]' <<<"$1"; }
providers() { osh sandbox provider list "$OWNER" "${OS[@]}" | awk 'NR > 1 {print $1}'; }
q() { local o; o="$("$@" 2>&1)" || { echo "$o"; echo "failed: $*"; return 1; }; }
PROBE="$(cat "$REPO/scripts/evidence/tool-call-probe.mjs")"
tool_call() {  # one read-only MCP tool call from node inside the sandbox; returns the probe's exit code
  osh sandbox exec "$OWNER" "${OS[@]}" --no-tty -- node --input-type=module -e "$PROBE"
}
report() {
  local p; p="$(full)"
  echo "sandbox $OWNER: $(sandbox_state "$OWNER"); providers: $(providers | tr '\n' ' ')"
  echo "effective policy allows: $(hosts "$p" | tr '\n' ' ')"
  if grep -q "$MCP" <<<"$p"; then echo "tools (MCP gateway): allowed"; else echo "tools (MCP gateway): DENIED (quarantine)"; fi
  if grep -q "$MAAS" <<<"$p"; then echo "chat (model): allowed"; else echo "chat (model): DENIED"; fi
}

sandbox_up "$OWNER"
pod_uid() { oc get pod "$OWNER" -n "$WS" -o jsonpath='{.metadata.uid}' 2>/dev/null; }
same_pod() { [ "$(pod_uid)" = "$UID0" ] && echo "same pod, no restart" || echo "POD CHANGED ($UID0 -> $(pod_uid))"; }
UID0="$(pod_uid)"
case "$CMD" in
status) report ;;
on)
  q osh policy set "$OWNER" "${OS[@]}" --policy "$REPO/gitops/platform/openshell/policy-quarantine.yaml" --wait
  if providers | grep -qx agent-identity; then q osh sandbox provider detach "$OWNER" agent-identity "${OS[@]}" --wait; fi
  report
  p="$(full)"; ! grep -q "$MCP" <<<"$p" || { echo "QUARANTINE INCOMPLETE: a rule still allows the MCP gateway"; exit 1; }
  if tool_call >/dev/null 2>&1; then echo "WARNING: a tool call still succeeded; the quarantine has not reached the running OpenClaw yet"; else echo "a tool call now fails (quarantine reached the running sandbox)"; fi
  echo "assistant of $OWNER quarantined ($(same_pod))" ;;
off)
  # the model path of policy-normal: the one the model provider's rule allows (it follows ASSISTANT_MODEL_NAME)
  model="$(full | grep -o '/models-as-a-service/[^/"]*/v1/chat/completions' | head -1 | cut -d/ -f3 || true)"
  model="${model:-${ASSISTANT_MODEL_NAME:-assistant-qwen38-27b}}"
  sed "s|/models-as-a-service/[^/]*/v1/chat/completions|/models-as-a-service/$model/v1/chat/completions|" \
    "$REPO/gitops/platform/openshell/policy-normal.yaml" > "$OS_TMP/policy-normal.yaml"
  q osh policy set "$OWNER" "${OS[@]}" --policy "$OS_TMP/policy-normal.yaml" --wait
  providers | grep -qx agent-identity || q osh sandbox provider attach "$OWNER" agent-identity "${OS[@]}" --wait
  report
  p="$(full)"; grep -q "$MCP" <<<"$p" || { echo "NOT BACK TO NORMAL: no rule allows the MCP gateway"; exit 1; }
  if tool_call; then echo "a read-only tool call succeeds again"
  else echo "POLICY ALLOWS THE MCP GATEWAY BUT THE TOOL CALL STILL FAILS: the attach did not reach the running OpenClaw"; exit 1; fi
  echo "assistant of $OWNER in normal operation, model $model ($(same_pod))" ;;
esac
