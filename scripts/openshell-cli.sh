# shellcheck shell=bash
# Sourced by the assistant scripts that talk to the private OpenShell gateway (assistant-night-job.sh,
# assistant-quarantine.sh): an oc port-forward to https://localhost:18080 when none answers (stopped on exit), the CLI
# signed in as openshell-provisioner when it is not (scripts/openshell-login.sh), workspace parasol-assistants.
#   osh <args>            the openshell CLI, stdin closed
#   sandbox_state <name>  Ready, Stopped, ... or empty when there is no such sandbox
#   sandbox_up <name>     start the sandbox when it is Stopped (a deleted pod leaves it Stopped in OpenShell 0.1.7), wait
#                         up to 5 min for Ready and, when it was not Ready on entry (stopped, or being started, e.g. by
#                         the memory scan), up to 4 min for OpenClaw (/healthz); returns 1 if not
# Temporary files go to $OS_TMP (removed on exit).
command -v openshell >/dev/null || { echo "openshell CLI 0.1.7 not on PATH"; exit 1; }
export OPENSHELL_GATEWAY="${OPENSHELL_GATEWAY:-parasol}"
WS=parasol-assistants
OS_PF="" OS_TMP="$(mktemp -d)"
trap '[ -z "$OS_PF" ] || { kill "$OS_PF"; wait "$OS_PF"; } 2>/dev/null || true; rm -rf "$OS_TMP"' EXIT
pf_up() {  # an oc port-forward to the private gateway when none answers (it can drop during a long run)
  curl -sk -m 3 -o /dev/null https://localhost:18080/ && return 0
  [ -z "$OS_PF" ] || { kill "$OS_PF"; wait "$OS_PF"; } 2>/dev/null || true
  oc port-forward -n openshell pod/openshell-0 18080:8080 >/dev/null 2>&1 & OS_PF=$!
  for _ in $(seq 1 15); do curl -sk -m 2 -o /dev/null https://localhost:18080/ && return 0; sleep 1; done
}
pf_up
# The CLI writes a WARN to STDOUT when its 20-minute token nears expiry (no refresh token), which corrupts any JSON we
# parse from its output. Re-login before that happens, so the token is always fresh for the next call.
OIDC_TOK="${XDG_CONFIG_HOME:-$HOME/.config}/openshell/gateways/$OPENSHELL_GATEWAY/oidc_token.json"
osh_login() { "$(dirname "${BASH_SOURCE[0]}")/openshell-login.sh" >&2; }
osh() {
  if [ -f "$OIDC_TOK" ]; then
    local exp; exp="$(jq -r '.expires_at // 0' "$OIDC_TOK" 2>/dev/null || echo 0)"
    [ "$(date +%s)" -lt $((exp - 120)) ] || osh_login
  fi
  pf_up
  openshell "$@" </dev/null
}
osh workspace list >/dev/null 2>&1 || osh_login
sandbox_state() { osh sandbox list --workspace "$WS" 2>/dev/null | awk -v n="$1" '$1 == n {print $NF}'; }
sandbox_up() {
  local s started=0; s="$(sandbox_state "$1")"
  [ "$s" = Ready ] || started=1   # not Ready on entry: OpenClaw may still be booting, whoever started it
  if [ "$s" = Stopped ]; then
    osh sandbox start "$1" --workspace "$WS" >/dev/null && echo "sandbox $1 was Stopped: started"
  fi
  for i in $(seq 1 60); do
    s="$(sandbox_state "$1")"; [ "$s" = Ready ] && break
    [ -n "$s" ] || { echo "no sandbox $1 in workspace $WS (scripts/assistant-provision.sh $1)"; return 1; }
    [ $((i % 6)) = 1 ] && echo "  sandbox $1: $s ($((i * 5))s)"; sleep 5
  done
  [ "$s" = Ready ] || { echo "sandbox $1 not Ready after 5 min ($s)"; return 1; }
  [ $started = 1 ] || return 0
  for i in $(seq 1 16); do   # OpenClaw's first start takes about 2 minutes
    osh sandbox exec "$1" --workspace "$WS" --no-tty -- curl -s -m 5 http://127.0.0.1:18789/healthz 2>/dev/null \
      | grep -q '"ok":true' && { echo "sandbox $1: OpenClaw up"; return 0; }
    echo "  OpenClaw in $1 not answering yet ($((i * 15))s)"; sleep 15
  done
  echo "OpenClaw in $1 not up 4 min after the start"; return 1
}
