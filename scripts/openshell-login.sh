#!/usr/bin/env bash
# openshell-login.sh : sign the openshell CLI (0.1.7) in to the private OpenShell gateway as its admin, without a
# browser and without a stored secret. A 15-minute token of ServiceAccount openshell/openshell-provisioner (minted with
# the caller's cluster-admin rights) is the client assertion for Keycloak client openshell-provisioner (realm parasol,
# client credentials, scripts/agent-clients.sh); the access token it returns (client role openshell-cli:openshell-admin,
# audience openshell-cli, 20 minutes, no refresh token) is written where the CLI keeps its login. Run it again for a
# new token. Also registers the gateway (OPENSHELL_GATEWAY, default parasol) at https://localhost:18080 (oc
# port-forward, see scripts/evidence/showcase4.sh) with the gateway's CA, rewritten on every run: both change with the
# cluster, and the CLI keeps them across clusters.
# In the assistant-ops runner (gitops/envs/assistant-ops) OPENSHELL_ASSERTION_FILE names its projected ServiceAccount token
# (audience = the realm issuer) and OPENSHELL_CLIENT=assistant-ops: the same grant, as its own Keycloak client.
# Files: ${XDG_CONFIG_HOME:-~/.config}/openshell/{active_gateway,gateways/<name>/{metadata.json,mtls/ca.crt,oidc_token.json}}.
# Nothing is printed but the result line.
set -euo pipefail
NAME="${OPENSHELL_GATEWAY:-parasol}"
CLIENT="${OPENSHELL_CLIENT:-openshell-provisioner}"
DOMAIN="$(oc get ingresses.config/cluster -o jsonpath='{.spec.domain}')"
ISSUER="https://sso.$DOMAIN/realms/parasol"
BASE="${XDG_CONFIG_HOME:-$HOME/.config}/openshell"
DIR="$BASE/gateways/$NAME"
umask 077
mkdir -p "$DIR/mtls"
jq -n --arg n "$NAME" --arg i "$ISSUER" '{name:$n, gateway_endpoint:"https://localhost:18080", is_remote:true,
  gateway_port:0, auth_mode:"oidc", oidc_issuer:$i, oidc_client_id:"openshell-cli"}' > "$DIR/metadata.json"
oc get secret openshell-server-tls -n openshell -o jsonpath='{.data.ca\.crt}' | base64 -d > "$DIR/mtls/ca.crt"
[ -f "$BASE/active_gateway" ] || printf '%s' "$NAME" > "$BASE/active_gateway"
assertion() {
  if [ -n "${OPENSHELL_ASSERTION_FILE:-}" ]; then tr -d '\n' < "$OPENSHELL_ASSERTION_FILE"
  else oc create token openshell-provisioner -n openshell --audience="$ISSUER" --duration=15m | tr -d '\n'; fi
}
resp="$(assertion \
  | curl -sS -m 60 "$ISSUER/protocol/openid-connect/token" -d grant_type=client_credentials \
      -d client_assertion_type=urn:ietf:params:oauth:client-assertion-type:jwt-bearer --data-urlencode client_assertion@-)"
jq -e --arg i "$ISSUER" --arg c "$CLIENT" 'select(.access_token) | {access_token, expires_at: ((now | floor) + .expires_in), issuer: $i,
  client_id: $c}' <<<"$resp" > "$DIR/oidc_token.json.new" 2>/dev/null || {
  rm -f "$DIR/oidc_token.json.new"
  echo "openshell-login: Keycloak refused $CLIENT: $(jq -r '.error_description // .error // "no answer"' <<<"$resp" 2>/dev/null || echo "no answer")"
  exit 1; }
unset resp
mv "$DIR/oidc_token.json.new" "$DIR/oidc_token.json"
echo "openshell CLI: gateway $NAME, signed in as $CLIENT (token for 20 min)"
