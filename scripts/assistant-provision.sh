#!/usr/bin/env bash
# assistant-provision.sh <owner> : provision the personal assistant of <owner> (a user of realm parasol). Idempotent.
#
# Keycloak: the assistant is its own principal, client agent-<owner>:
#  - confidential, no secret: it authenticates with the SPIFFE ID of its OpenShell sandbox
#    spiffe://parasol-demo/ns/parasol-assistants/sandbox/<owner> (federated client authentication through identity
#    provider 'spiffe', scripts/agent-clients.sh); the sandbox supervisor obtains its tokens (client credentials)
#  - service account only (no browser, no password grant, no token exchange); tokens live 2 minutes
#  - client scopes basic and profile only, NO roles scope: resource_access, aud for the tool servers, groups, owner,
#    owner_name and owner_enabled come only from the mapper agent-effective-permissions (the owner's current tool roles
#    within realm role agent-ceiling, narrowed by the owner's agent_tools ticks); an audience mapper adds the MCP
#    gateway resource (https://mcp.apps.<domain>/mcp)
#  - its service-account user carries type=agent and owner=<owner> (admin-only attributes) and is in group agents
#  - the owner gets account roles view-profile and manage-account, and the account-console client its default scopes
#    (Account Console; names and email stay admin-only),
#    and, when the client is first created, agent_tools ticks = every ceiling tool the owner holds
#  - public client assistant-ui-<owner> (PKCE S256, no secret) for the sign-in in front of the assistant
#    (gitops/envs/assistant-secured, Route assistant-<owner> in namespace openshell)
# OpenShell (workspace parasol-assistants, files in gitops/envs/assistant-secured and assistant-common), as gateway admin without a browser
# or a secret (scripts/openshell-login.sh: ServiceAccount openshell/openshell-provisioner -> Keycloak):
#  - provider agent-identity (profile parasol-agent-identity): the supervisor's token grant with the sandbox SPIFFE ID,
#    injected into MCP calls; provider maas-<owner> (profile parasol-maas-assistant): a MaaS key on subscription
#    parasol-tier-assistant, minted here and held only by the OpenShell gateway (the sandbox sees a placeholder);
#    ROTATE_MAAS_KEY=1 puts a new key into the provider; every other key of the assistant is revoked; the sandbox's pod
#    is restarted so OpenClaw drops the old key (about 3 minutes)
#  - sandbox <owner> from the allowed OpenClaw digest with policy-normal (model path = ASSISTANT_MODEL_NAME), CronJob
#    workspace-sticky-<owner> (the workspace sticky bit at every start), the OpenClaw configuration, persona and skill
#    catalog (uploaded when their content changed), the exposure "ui" (strip) and the night job (OpenClaw automation
#    night-mail-check, scripts/assistant-night-job.sh)
# Needs scripts/agent-clients.sh (identity providers, ceiling, user profile, openshell-provisioner),
# scripts/portal-users.sh (realm admin), the Keycloak image with the mapper (scripts/keycloak-agent-image.sh) and the
# openshell CLI 0.1.7 on PATH. Nothing secret is created or printed.
# assistant-provision.sh <owner> --ticks check|reset : only the owner's agent_tools ticks against the provisioned set
# (every ceiling tool the owner holds): print them, or put them back (scripts/reset.sh); nothing else is touched.
set -euo pipefail
OWNER="${1:?usage: $0 <owner username> [--ticks check|reset]}"
case "$OWNER" in *[!a-z0-9.-]*) echo "owner must be a lowercase username (a-z 0-9 . -)"; exit 2;; esac
case "$OWNER" in *[!a-z0-9-]*|*--*|-*|*-) echo "owner $OWNER cannot name a sandbox (a-z 0-9 single -)"; exit 2;; esac
CLIENT="agent-$OWNER"
SPIFFE_ID="spiffe://parasol-demo/ns/parasol-assistants/sandbox/$OWNER"

DOMAIN="$(oc get ingresses.config/cluster -o jsonpath='{.spec.domain}')"
KC="https://sso.${DOMAIN}"
API="$KC/admin/realms/parasol"

# Realm parasol's own administrator (admin/admin, realm-management realm-admin, scripts/portal-users.sh), never the
# master realm. Login form and bearer go through stdin and a 0600 header file, not the command line.
HDR="$(mktemp)"; chmod 600 "$HDR"; trap 'rm -f "$HDR"' EXIT
admin_token() {
  local t
  t="$(printf 'grant_type=password&client_id=admin-cli&username=admin&password=admin' \
    | curl -sk -m 60 "$KC/realms/parasol/protocol/openid-connect/token" --data-binary @- | jq -r .access_token)"
  [ -n "$t" ] && [ "$t" != null ] || { echo "failed to get a realm parasol admin token (user admin, scripts/portal-users.sh)"; exit 1; }
  printf 'Authorization: Bearer %s\nContent-Type: application/json\n' "$t" > "$HDR"
  TOKEN_AT=$(date +%s)
}
admin_token
kc() { [ $(( $(date +%s) - TOKEN_AT )) -lt 240 ] || admin_token; curl -sk -m 60 -H @"$HDR" "$@"; }
cuuid() { kc -G "$API/clients" --data-urlencode "clientId=$1" | jq -r '.[0].id // empty'; }

# ===== Keycloak =====
OID="$(kc -G "$API/users" --data-urlencode "username=$OWNER" --data-urlencode exact=true | jq -r '.[0].id // empty')"
[ -n "$OID" ] || { echo "user $OWNER not found in realm parasol"; exit 1; }
kc -o /dev/null -w '%{http_code}' "$API/roles/agent-ceiling" | grep -q 200 || { echo "role agent-ceiling missing: run scripts/agent-clients.sh"; exit 1; }
# the provisioned ticks: every ceiling tool the owner holds (JSON array of tool names)
held_tools() {
  kc "$API/roles/agent-ceiling/composites" | jq -r '.[] | select(.clientRole and (.name|startswith("tool:"))) | "\(.containerId) \(.name)"' \
    | while read -r c r; do
        kc "$API/users/$OID/role-mappings/clients/$c/composite" | jq -r --arg r "$r" '.[] | select(.name==$r) | .name | ltrimstr("tool:")'
      done | jq -R . | jq -s -c 'unique'
}
ticks() { kc "$API/users/$OID" | jq -c '.attributes.agent_tools // [] | unique'; }
set_ticks() {
  local held; held="$(held_tools)"
  kc "$API/users/$OID" | jq -c --argjson t "$held" '.attributes = ((.attributes // {}) + {agent_tools:$t})' \
    | kc -X PUT "$API/users/$OID" -d @- -o /dev/null -w "$OWNER agent_tools = $(jq -r 'join(" ")' <<<"$held") http=%{http_code}\n"
}
case "${2:-}" in
--ticks)
  case "${3:-}" in
  reset) set_ticks; exit 0 ;;
  check) held="$(held_tools)" now="$(ticks)"
         if [ "$held" = "$now" ]; then echo "ok   $OWNER agent_tools = provisioned set ($(jq -r 'join(" ")' <<<"$now"))"; exit 0; fi
         echo "FAIL $OWNER agent_tools $(jq -r 'join(" ")' <<<"$now"), provisioned set $(jq -r 'join(" ")' <<<"$held")"; exit 1 ;;
  *) echo "usage: $0 <owner> --ticks check|reset"; exit 2 ;;
  esac ;;
"") ;;
*) echo "usage: $0 <owner username> [--ticks check|reset]"; exit 2 ;;
esac

# --- client agent-<owner> ---
JSON="$(jq -nc --arg cid "$CLIENT" --arg o "$OWNER" --arg sub "$SPIFFE_ID" '{
  clientId:$cid, name:("Personal assistant of " + $o + " (agent identity)"), enabled:true, protocol:"openid-connect",
  publicClient:false, clientAuthenticatorType:"federated-jwt", serviceAccountsEnabled:true,
  standardFlowEnabled:false, implicitFlowEnabled:false, directAccessGrantsEnabled:false, fullScopeAllowed:false,
  attributes:{"jwt.credential.issuer":"spiffe", "jwt.credential.sub":$sub, "access.token.lifespan":"120",
    "standard.token.exchange.enabled":"false"},
  defaultClientScopes:["basic","profile"], optionalClientScopes:[]}')"
CID="$(cuuid "$CLIENT")"
NEW=0
if [ -z "$CID" ]; then
  NEW=1
  kc -X POST "$API/clients" -d "$JSON" -o /dev/null -w "client $CLIENT create http=%{http_code}\n"
  CID="$(cuuid "$CLIENT")"
else
  kc -X PUT "$API/clients/$CID" -d "$JSON" -o /dev/null -w "client $CLIENT update http=%{http_code}\n"
fi
[ -n "$CID" ] || { echo "client $CLIENT not created"; exit 1; }

# client scopes: exactly basic + profile as defaults, no optional ones (an update ignores the lists above)
SCOPES="$(kc "$API/client-scopes")"
for kind in default optional; do
  for s in $(kc "$API/clients/$CID/$kind-client-scopes" | jq -r '.[].id'); do
    name="$(jq -r --arg i "$s" '.[]|select(.id==$i)|.name' <<<"$SCOPES")"
    [ "$kind" = default ] && { [ "$name" = basic ] || [ "$name" = profile ]; } && continue
    kc -X DELETE "$API/clients/$CID/$kind-client-scopes/$s" -o /dev/null -w "$CLIENT remove $kind scope $name http=%{http_code}\n"
  done
done
for name in basic profile; do
  s="$(jq -r --arg n "$name" '.[]|select(.name==$n)|.id' <<<"$SCOPES")"
  kc -X PUT "$API/clients/$CID/default-client-scopes/$s" -o /dev/null -w "$CLIENT default scope $name http=%{http_code}\n"
done

# protocol mappers (by name; replaced when present so a re-run applies changes)
mapper() {  # $1 = mapper JSON with .name
  local name id
  name="$(jq -r .name <<<"$1")"
  id="$(kc "$API/clients/$CID/protocol-mappers/models" | jq -r --arg n "$name" '.[]|select(.name==$n)|.id')"
  if [ -n "$id" ]; then
    kc -X PUT "$API/clients/$CID/protocol-mappers/models/$id" -d "$(jq -c --arg i "$id" '.id=$i' <<<"$1")" \
      -o /dev/null -w "$CLIENT mapper $name update http=%{http_code}\n"
  else
    kc -X POST "$API/clients/$CID/protocol-mappers/models" -d "$1" -o /dev/null -w "$CLIENT mapper $name http=%{http_code}\n"
  fi
}
mapper '{"name":"agent-effective-permissions","protocol":"openid-connect","protocolMapper":"agent-effective-permissions",
  "config":{"access.token.claim":"true","id.token.claim":"false","userinfo.token.claim":"false","introspection.token.claim":"true"}}'
mapper "$(jq -nc --arg a "https://mcp.$DOMAIN/mcp" '{name:"audience-mcp-gateway",protocol:"openid-connect",
  protocolMapper:"oidc-audience-mapper",config:{"included.custom.audience":$a,"access.token.claim":"true",
  "id.token.claim":"false","introspection.token.claim":"true"}}')"

# --- the agent principal: service-account user, owner link, group agents ---
SA="$(kc "$API/clients/$CID/service-account-user" | jq -r '.id // empty')"
[ -n "$SA" ] || { echo "no service-account user for $CLIENT"; exit 1; }
kc "$API/users/$SA" | jq -c --arg o "$OWNER" '.attributes = ((.attributes // {}) + {type:["agent"], owner:[$o]})' \
  | kc -X PUT "$API/users/$SA" -d @- -o /dev/null -w "$CLIENT principal type=agent owner=$OWNER http=%{http_code}\n"
[ "$(kc "$API/users/$SA" | jq -r '.attributes.owner[0] // empty')" = "$OWNER" ] || \
  { echo "owner attribute not stored (user profile lacks 'owner': run scripts/agent-clients.sh)"; exit 1; }
GID="$(kc -G "$API/groups" --data-urlencode search=agents --data-urlencode exact=true | jq -r '.[]|select(.name=="agents")|.id' | head -1)"
[ -n "$GID" ] || { echo "group agents missing: run scripts/agent-clients.sh"; exit 1; }
kc -X PUT "$API/users/$SA/groups/$GID" -o /dev/null -w "$CLIENT principal in group agents http=%{http_code}\n"

# --- the owner manages the ticks in the Account Console: account roles view-profile and manage-account (the demo
#     users are imported without account roles); names and email are admin-only in the user profile ---
ACC="$(cuuid account)"
AR="$(for r in view-profile manage-account; do kc "$API/clients/$ACC/roles/$r"; done | jq -s -c .)"
kc -X POST "$API/users/$OID/role-mappings/clients/$ACC" -d "$AR" -o /dev/null -w "$OWNER -> account view-profile, manage-account http=%{http_code}\n"
# The realm import leaves the built-in account-console client without default scopes: its token then has no sub and no
# account roles, and the Account Console answers 403. Give it Keycloak's standard ones.
ACC_UI="$(cuuid account-console)"
for s in basic roles profile email; do
  SID="$(kc "$API/client-scopes" | jq -r --arg n "$s" '.[]|select(.name==$n)|.id')"
  kc -X PUT "$API/clients/$ACC_UI/default-client-scopes/$SID" -o /dev/null -w "account-console default scope $s http=%{http_code}\n"
done

# --- the owner's initial ticks, only when the assistant is created: every ceiling tool the owner holds (a re-run never
#     re-ticks what the owner unticked) ---
if [ "$NEW" = 1 ]; then
  set_ticks
else
  echo "$OWNER agent_tools kept: $(kc "$API/users/$OID" | jq -r '.attributes.agent_tools // [] | join(" ")')"
fi
echo "keycloak: $CLIENT ready (SPIFFE ID $SPIFFE_ID)"

# ===== Sign-in client =====
# Public client (no secret), authorization code with PKCE S256 only, one exact redirect URI: the owner's Route.
UI_CLIENT="assistant-ui-$OWNER"
UI_HOST="assistant-$OWNER-openshell.$DOMAIN"
JSON="$(jq -nc --arg cid "$UI_CLIENT" --arg o "$OWNER" --arg r "https://$UI_HOST/oauth2/callback" '{
  clientId:$cid, name:("Sign-in to the personal assistant of " + $o), enabled:true, protocol:"openid-connect",
  publicClient:true, standardFlowEnabled:true, implicitFlowEnabled:false, directAccessGrantsEnabled:false,
  serviceAccountsEnabled:false, frontchannelLogout:false, redirectUris:[$r], webOrigins:[],
  attributes:{"pkce.code.challenge.method":"S256", "oauth2.device.authorization.grant.enabled":"false"}}')"
UID_="$(cuuid "$UI_CLIENT")"
if [ -z "$UID_" ]; then
  kc -X POST "$API/clients" -d "$JSON" -o /dev/null -w "client $UI_CLIENT create http=%{http_code}\n"
else
  kc -X PUT "$API/clients/$UID_" -d "$JSON" -o /dev/null -w "client $UI_CLIENT update http=%{http_code}\n"
fi
[ -n "$(cuuid "$UI_CLIENT")" ] || { echo "client $UI_CLIENT not created"; exit 1; }

# ===== OpenShell =====
REPO="$(cd "$(dirname "$0")/.." && pwd)"
ENVDIR="$REPO/gitops/envs/assistant-secured"
COMMON="$REPO/gitops/envs/assistant-common"   # persona, skill catalog and night job, shared with the unsecured side
WS=parasol-assistants
SBX="$OWNER"
MODEL="${ASSISTANT_MODEL_NAME:-assistant-qwen38-27b}"
IMAGE=ghcr.io/openclaw/openclaw@sha256:00929d7ac24933c827524f6c8ef69b30cc2196afee91266a3c4ad95f16cb7300
FIXER_IMAGE=registry.access.redhat.com/ubi9/ubi-minimal@sha256:08d4c70f1baf6537a0728656cf7942d561e74a35916509d205b6519861266352
export OPENSHELL_GATEWAY="${OPENSHELL_GATEWAY:-parasol}"
OS=(--workspace "$WS")
osh() { openshell "$@" </dev/null; }
sx() { osh sandbox exec "$SBX" "${OS[@]}" --no-tty -- "$@"; }   # run a command in the sandbox
q() { local o; o="$("$@" 2>&1)" || { echo "$o"; echo "failed: $*"; return 1; }; }   # quiet unless it fails

command -v openshell >/dev/null || { echo "openshell CLI 0.1.7 not on PATH"; exit 1; }
oc get maasmodelref "$MODEL" -n models-as-a-service >/dev/null 2>&1 || { echo "MaaS model $MODEL missing (ASSISTANT_MODEL_NAME, bootstrap.sh)"; exit 1; }
PF="" TMP="$(mktemp -d)" KEY_POD="" ORPHAN_KEY=""
cleanup() {
  # a key minted but not stored in its provider is revoked; the mint pod goes
  [ -z "$ORPHAN_KEY" ] || maas revoke "$ORPHAN_KEY" || echo "COULD NOT REVOKE MaaS key $ORPHAN_KEY: revoke it (DELETE /maas-api/v1/api-keys/$ORPHAN_KEY)"
  [ -z "$KEY_POD" ] || oc -n "$NS_T" delete pod "$KEY_POD" --wait=false >/dev/null 2>&1 || true
  rm -rf "$HDR" "$TMP"; [ -z "$PF" ] || kill "$PF" 2>/dev/null || true
}
trap cleanup EXIT
if ! curl -sk -m 3 -o /dev/null https://localhost:18080/; then
  oc port-forward -n openshell pod/openshell-0 18080:8080 >/dev/null 2>&1 & PF=$!
  for _ in $(seq 1 15); do curl -sk -m 2 -o /dev/null https://localhost:18080/ && break; sleep 1; done
fi
# OpenShell admin without a browser: a fresh 20-minute token for Keycloak client openshell-provisioner
"$REPO/scripts/openshell-login.sh"
q osh workspace list

# workspace (gateway state, not a Kubernetes object)
if osh workspace list | awk '{print $1}' | grep -qx "$WS"; then echo "workspace $WS exists"
else q osh workspace create --name "$WS"; echo "workspace $WS created"; fi

# provider profiles, rendered for this cluster and model; the description carries the hash of what was imported, an
# update (it needs the current resource_version) only when it changed
render() { sed -e "s|@APPS@|$DOMAIN|g" -e "s|@MODEL@|$MODEL|g" -e "s|@OWNER@|$OWNER|g" "$1"; }
for p in agent-identity maas-assistant; do
  render "$ENVDIR/openshell/profile-$p.yaml" > "$TMP/p.yaml"
  rev="$(shasum -a 256 < "$TMP/p.yaml" | cut -c1-16)"
  sed "s|^description: .*|& [rev $rev]|" "$TMP/p.yaml" > "$TMP/profile-$p.yaml"
  cur="$(osh profile export "parasol-$p" "${OS[@]}" 2>/dev/null || true)"
  if [ -z "$cur" ]; then
    q osh profile import "${OS[@]}" --file "$TMP/profile-$p.yaml"; echo "profile parasol-$p $rev imported"
  elif grep -q "\[rev $rev\]" <<<"$cur"; then
    echo "profile parasol-$p $rev exists"
  else
    sed -i.bak "1a\\
resource_version: $(awk '/^resource_version:/ {print $2}' <<<"$cur")
" "$TMP/profile-$p.yaml"
    q osh profile update "${OS[@]}" --file "$TMP/profile-$p.yaml" "parasol-$p"; echo "profile parasol-$p $rev updated"
  fi
done

# the assistant's MaaS keys at maas-api (scripts/maas-api-keys.sh: maas_pod, maas revoke-other [keep-id] | mint | revoke <id>)
. "$REPO/scripts/maas-api-keys.sh"
KEY_NAME="parasol-assistant-$OWNER" KEY_SUB=parasol-tier-assistant KEY_TTL=30d KEY_DESC="personal assistant of $OWNER"

# providers: one agent-identity for every assistant (the SPIFFE ID picks the Keycloak client); one MaaS key per owner,
# minted only when its provider is missing (a re-run keeps the key)
PROVIDERS="$(osh provider list "${OS[@]}" | awk 'NR > 1 {print $1}')"
if grep -qx agent-identity <<<"$PROVIDERS"; then echo "provider agent-identity exists"
else q osh provider create "${OS[@]}" --name agent-identity --type parasol-agent-identity --runtime-credentials; echo "provider agent-identity created"; fi
# MaaS key: minted only when provider maas-<owner> is missing, or on request (ROTATE_MAAS_KEY=1: a new key goes into the
# provider in place; the running OpenClaw keeps resolving the key it started with, now revoked, so the sandbox's pod is
# restarted below). Minted from inside the cluster (the MaaS gateway is ClusterIP) as
# ServiceAccount parasol-maas-tiers/maas-tier-client, whose group subscription parasol-tier-assistant admits; never
# printed, never in a Secret. Afterwards every other active key of this assistant (parasol-assistant-<owner>) is
# revoked; a key that does not reach the provider is revoked on exit.
HAVE=0 ROTATED=0; grep -qx "maas-$OWNER" <<<"$PROVIDERS" && HAVE=1
if [ $HAVE = 1 ] && [ "${ROTATE_MAAS_KEY:-0}" != 1 ]; then
  echo "provider maas-$OWNER exists (key kept; ROTATE_MAAS_KEY=1 replaces it)"
else
  maas_pod "assistant-key-$OWNER-$RANDOM"
  [ $HAVE = 1 ] || maas revoke-other   # nothing holds them: revoke before minting
  read -r new_id MAAS_API_KEY < <(maas mint) || true
  [[ "${MAAS_API_KEY:-}" == sk-* ]] || { echo "MaaS did not return a key on parasol-tier-assistant"; exit 1; }
  ORPHAN_KEY="$new_id"
  echo "MaaS key $new_id (parasol-assistant-$OWNER, parasol-tier-assistant, 30 days) minted"
  export MAAS_API_KEY
  if [ $HAVE = 1 ]; then
    q osh provider update "maas-$OWNER" "${OS[@]}" --credential MAAS_API_KEY --wait
    echo "provider maas-$OWNER updated with key $new_id"; ROTATED=1
  else
    q osh provider create "${OS[@]}" --name "maas-$OWNER" --type parasol-maas-assistant --credential MAAS_API_KEY
    echo "provider maas-$OWNER created with key $new_id"
  fi
  unset MAAS_API_KEY
  ORPHAN_KEY=""
  maas revoke-other "$new_id"
fi

# sandbox: OpenClaw by digest; its main process waits for the uploaded config and the sticky bit
sed "s|/models-as-a-service/[^/]*/v1/chat/completions|/models-as-a-service/$MODEL/v1/chat/completions|" \
  "$REPO/gitops/platform/openshell/policy-normal.yaml" > "$TMP/policy-normal.yaml"
state() { osh sandbox list "${OS[@]}" 2>/dev/null | awk -v n="$SBX" '$1 == n {print $NF}'; }
# after a key rotation: delete the sandbox's pod (OpenShell 0.1.7 then reports the sandbox Stopped; the workspace PVC
# stays) and start it below, so OpenClaw starts on the new key
if [ $ROTATED = 1 ] && oc get pod "$SBX" -n "$WS" >/dev/null 2>&1; then
  oc delete pod "$SBX" -n "$WS" --wait=true --timeout=120s >/dev/null
  for i in $(seq 1 36); do [ "$(state)" = Stopped ] && break; echo "  sandbox $SBX: $(state) after its pod was deleted ($((i * 5))s)"; sleep 5; done
  echo "sandbox $SBX: pod deleted for the new key ($(state))"
fi
if [ "$(state)" = Stopped ]; then
  # the memory scan may start it at the same moment: a failed start is fine when it is no longer Stopped
  q osh sandbox start "$SBX" "${OS[@]}" || [ "$(state)" != Stopped ]; echo "sandbox $SBX was stopped: started"
elif [ -n "$(state)" ]; then
  echo "sandbox $SBX exists ($(state))"
else
  osh sandbox create "${OS[@]}" --name "$SBX" --from "$IMAGE" --policy "$TMP/policy-normal.yaml" \
    --provider agent-identity --provider "maas-$OWNER" --no-auto-providers --cpu 1 --memory 4Gi \
    --env TMPDIR=/tmp --env OPENCLAW_CONFIG_READONLY=1 --label "parasol.io/owner=$OWNER" --restart-policy on-failure --no-tty --detach --no-credential-warnings -- \
    sh -c 'until [ -k /sandbox ] && [ -f /sandbox/.openclaw/openclaw.json ]; do sleep 2; done; exec node /app/docker-entrypoint.mjs node /app/openclaw.mjs gateway' \
    > "$TMP/create.out" 2>&1 || { cat "$TMP/create.out"; echo "sandbox $SBX not created"; exit 1; }
  grep -m1 -i created "$TMP/create.out" || cat "$TMP/create.out"
fi
for i in $(seq 1 60); do [ "$(state)" = Ready ] && break; echo "  sandbox $SBX: $(state) ($((i * 5))s)"; sleep 5; done
[ "$(state)" = Ready ] || { echo "sandbox $SBX not Ready after 5 min"; exit 1; }
# a model switch (scripts/switch-agent-model.sh --role assistant) or another trace collector host (or none yet):
# policy-normal again, on the new model path; a quarantined sandbox (policy-quarantine has no model rule of its own) is
# left as it is
live="$(osh policy get "$SBX" "${OS[@]}" --full -o json)"
cur="$(jq -r '.policy.network_policies.maas.endpoints[0].rules[0].allow.path // empty' <<<"$live")"
col="$(awk '/^  otel_collector:/ {f = 1} f && /host:/ {print $NF; exit}' "$TMP/policy-normal.yaml")"
if [ -n "$cur" ] && { [ "$cur" != "/models-as-a-service/$MODEL/v1/chat/completions" ] ||
                      [ -z "$(jq -r '.policy.network_policies.memory_guard // empty' <<<"$live")" ] ||
                      [ "$(jq -r '.policy.network_policies.otel_collector.endpoints[0].host // empty' <<<"$live")" != "$col" ]; }; then
  q osh policy set "$SBX" "${OS[@]}" --policy "$TMP/policy-normal.yaml" --wait; echo "sandbox $SBX: policy-normal on model $MODEL (was $cur)"
fi
# OCSF-JSON lines in the supervisor log: the source of the sandbox alerts (gitops/platform/openshell/denial-exporter)
q osh settings set "$SBX" "${OS[@]}" --key ocsf_json_enabled --value true

# The workspace PVC root (root:<fsGroup> 2775, kubelet fsGroup) needs the sticky bit: OpenClaw refuses a group-writable
# ancestor without it, and its main process waits for it (entrypoint above). CronJob workspace-sticky-<owner> sets it
# every 2 minutes: the only fixer shape admitted in a workspace namespace (vap-agent-pods.yaml, isFixerPod: job-controller,
# SA ws-fixer, Job name workspace-sticky-*, this image, command, mount and securityContext, no env), on the sandbox's
# node (RWO volume). It runs as root (the only user that may chmod the volume root; ws-fixer keeps SCC anyuid, the
# admission policy pins the whole container) with the fsGroup as its group: without it chmod clears the setgid bit, and on the next sandbox start kubelet
# (fsGroupChangePolicy OnRootMismatch) re-applies the fsGroup to the whole volume, which makes every OpenClaw directory
# group-writable and OpenClaw refuses to start.
oc get sa ws-fixer -n "$WS" >/dev/null 2>&1 || oc create sa ws-fixer -n "$WS" >/dev/null
q oc adm policy add-scc-to-user anyuid -z ws-fixer -n "$WS"
NAMEHASH="$(oc get pod "$SBX" -n "$WS" -o jsonpath='{.metadata.labels.agents\.x-k8s\.io/sandbox-name-hash}')"
FSGROUP="$(oc get pod "$SBX" -n "$WS" -o jsonpath='{.spec.securityContext.fsGroup}')"
[ -n "$FSGROUP" ] || { echo "sandbox pod $SBX has no fsGroup"; exit 1; }
[ -n "$NAMEHASH" ] || { echo "sandbox pod $SBX has no agents.x-k8s.io/sandbox-name-hash label"; exit 1; }
q oc apply -f - <<YAML
apiVersion: batch/v1
kind: CronJob
metadata: {name: workspace-sticky-$SBX, namespace: $WS, labels: {parasol.io/owner: $OWNER}}
spec:
  schedule: "*/2 * * * *"
  concurrencyPolicy: Forbid
  startingDeadlineSeconds: 60
  successfulJobsHistoryLimit: 0     # finished fixer pods would hold the volume (pvc-protection) when the sandbox is deleted
  failedJobsHistoryLimit: 1
  jobTemplate:
    spec:
      backoffLimit: 0
      activeDeadlineSeconds: 90
      ttlSecondsAfterFinished: 120
      template:
        spec:
          serviceAccountName: ws-fixer
          automountServiceAccountToken: false
          restartPolicy: Never
          affinity:
            podAffinity:
              requiredDuringSchedulingIgnoredDuringExecution:
                - topologyKey: kubernetes.io/hostname
                  labelSelector:
                    matchLabels: {agents.x-k8s.io/sandbox-name-hash: "$NAMEHASH", openshell.ai/boundary-role: workload}
          containers:
            - name: chmod
              image: $FIXER_IMAGE
              command: ["/usr/bin/sh", "-c", "/usr/bin/chmod +t /ws && /usr/bin/stat -c '%a %u %g' /ws"]
              securityContext: {runAsUser: 0, runAsGroup: $FSGROUP, allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
              volumeMounts: [{name: ws, mountPath: /ws}]
          volumes: [{name: ws, persistentVolumeClaim: {claimName: workspace-$SBX}}]
YAML
for i in $(seq 1 18); do sx test -k /sandbox && break; echo "  waiting for CronJob workspace-sticky-$SBX to set the sticky bit ($((i * 10))s)"; sleep 10; done
sx test -k /sandbox || { oc get jobs,pods -n "$WS" -l batch.kubernetes.io/job-name 2>&1 | tail -5; echo "sticky bit not set after 3 min"; exit 1; }
echo "sandbox $SBX: workspace sticky bit set (CronJob workspace-sticky-$SBX keeps it)"

# OpenClaw configuration, persona and the memory guard plugin (gitops/envs/assistant-secured/memory-guard), uploaded
# when their content changed (the marker holds the hash of what was uploaded). The plugin goes first: on a new sandbox
# OpenClaw starts as soon as openclaw.json exists, and that file names the plugin's path.
render "$ENVDIR/openclaw.json" > "$TMP/openclaw.json"
cfg_rev="$(cat "$TMP/openclaw.json" "$COMMON"/persona/* "$ENVDIR"/memory-guard/* | shasum -a 256 | cut -c1-16)"
if [ "$(sx cat /sandbox/.openclaw/.parasol-config-rev 2>/dev/null | tr -d '\r')" = "$cfg_rev" ]; then
  echo "sandbox $SBX: configuration $cfg_rev already uploaded"
else
  q sx mkdir -p -m 700 /sandbox/.openclaw/workspace
  q sx sh -c 'rm -rf /sandbox/.openclaw/extensions/parasol-memory-guard && mkdir -p -m 700 /sandbox/.openclaw/extensions/parasol-memory-guard'
  for f in "$ENVDIR"/memory-guard/*; do
    n="$(basename "$f")"; cp "$f" "$TMP/guard-$n"
    q osh sandbox upload "$SBX" "${OS[@]}" "$TMP/guard-$n" "/sandbox/.openclaw/extensions/parasol-memory-guard/$n"
  done
  q osh sandbox upload "$SBX" "${OS[@]}" "$TMP/openclaw.json" /sandbox/.openclaw/openclaw.json
  # one file at a time from outside the Git tree (a file inside it uploads as a directory of that name)
  for f in "$COMMON"/persona/*; do
    n="$(basename "$f")"; cp "$f" "$TMP/$n"; q sx rm -rf "/sandbox/.openclaw/workspace/$n"
    q osh sandbox upload "$SBX" "${OS[@]}" "$TMP/$n" "/sandbox/.openclaw/workspace/$n"
  done
  q sx sh -c "chmod 600 /sandbox/.openclaw/openclaw.json && echo $cfg_rev > /sandbox/.openclaw/.parasol-config-rev"
  echo "sandbox $SBX: configuration $cfg_rev uploaded (openclaw.json, persona $(cd "$COMMON/persona" && echo *), memory guard)"
  # A running OpenClaw keeps the plugins and config it started with: stop and start the sandbox (workspace kept)
  if [ "$(sx sh -c 'ps -o args' 2>/dev/null | grep -c '[o]penclaw-gateway')" -gt 0 ]; then
    q osh sandbox stop "$SBX" "${OS[@]}"
    for i in $(seq 1 24); do [ "$(state)" = Stopped ] && break; sleep 5; done
    q osh sandbox start "$SBX" "${OS[@]}"
    for i in $(seq 1 60); do [ "$(state)" = Ready ] && break; sleep 5; done
    [ "$(state)" = Ready ] || { echo "sandbox $SBX not Ready after a restart (5 min)"; exit 1; }
    echo "sandbox $SBX: restarted to load the new configuration"
  fi
fi

# Parasol skill catalog: pushed through the gateway, never pulled by the sandbox; replaced as a whole
cat_rev="$(cd "$COMMON/skill-catalog" && find . -type f | LC_ALL=C sort | xargs shasum -a 256 | shasum -a 256 | cut -c1-16)"
if [ "$(sx cat /sandbox/parasol-catalog/skills/.catalog-rev 2>/dev/null | tr -d '\r')" = "$cat_rev" ]; then
  echo "sandbox $SBX: skill catalog $cat_rev already published"
else
  mkdir -p "$TMP/skills"; cp -R "$COMMON/skill-catalog/." "$TMP/skills/"; echo "$cat_rev" > "$TMP/skills/.catalog-rev"
  q sx sh -c 'rm -rf /sandbox/parasol-catalog/skills && mkdir -p /sandbox/parasol-catalog'
  q osh sandbox upload "$SBX" "${OS[@]}" "$TMP/skills" /sandbox/parasol-catalog/ --no-git-ignore
  echo "sandbox $SBX: skill catalog $cat_rev published ($(cd "$COMMON/skill-catalog" && echo */ | tr -d /))"
fi

# OpenClaw up (first start takes about 2 minutes)
for i in $(seq 1 28); do
  sx curl -s -m 5 http://127.0.0.1:18789/healthz 2>/dev/null | grep -q '"ok":true' && break
  echo "  OpenClaw in $SBX not answering yet ($((i * 15))s)"; sleep 15
done
sx curl -s -m 5 http://127.0.0.1:18789/healthz 2>/dev/null | grep -q '"ok":true' || { echo "OpenClaw in $SBX not up after 7 min"; exit 1; }
echo "sandbox $SBX: OpenClaw up"
# The memory guard must be loaded: OpenClaw skips a plugin that fails to load and runs on without it (fail-open).
guard="$(sx sh -c 'cd /app && node openclaw.mjs plugins list --json 2>/dev/null' | sed -n '/^[[{]/,$p' |
  jq -r '[(.plugins? // .)[] | select(.id == "parasol-memory-guard")][0].status // "missing"' 2>/dev/null || echo unreadable)"
[ "$guard" = loaded ] || { echo "sandbox $SBX: memory guard plugin $guard, not loaded"; exit 1; }
echo "sandbox $SBX: memory guard loaded"

# exposure for the sign-in proxy (strip: the gateway drops any Authorization header from the caller)
if osh service get "$SBX" ui "${OS[@]}" >/dev/null 2>&1; then echo "exposure $SBX/ui exists"
else q osh service expose "$SBX" 18789 ui "${OS[@]}"; echo "exposure $SBX/ui created (strip)"; fi

# night job: an OpenClaw automation (its own scheduler, in the sandbox), upserted by its declarationKey through
# OpenClaw's admin RPC on loopback as the owner (the same job is replaced, never duplicated), only when it differs.
# payload.timeoutSeconds (NIGHT_JOB_TIMEOUT in scripts/assistant-night-job.sh, secured only) ends a run that keeps
# retrying a withheld mail before it spends the tier's daily tokens.
job="$(render "$COMMON/night-job.json" | jq -c ".payload.timeoutSeconds = $(sed -n 's/^NIGHT_JOB_TIMEOUT=//p' "$REPO/scripts/assistant-night-job.sh")")"
rpc() { "$REPO/scripts/assistant-night-job.sh" "$OWNER" rpc "$@"; }
# a configuration uploaded above can restart the gateway after /healthz answered (a diagnostics or plugin change):
# the first admin RPC gets 12 tries, 10 s apart (each try may itself wait up to 60 s)
for i in $(seq 1 12); do
  crons="$(rpc cron.list '{}' 2>"$TMP/rpc.err")" && jq -e .ok <<<"$crons" >/dev/null 2>&1 && break
  [ "$i" -lt 12 ] || { echo "OpenClaw admin RPC in $SBX failed 12 times; last answer:"; echo "$crons" | tail -5; tail -5 "$TMP/rpc.err"; }
  echo "  OpenClaw admin RPC in $SBX not answering yet (try $i of 12)"; sleep 10
done
if jq -e --argjson d "$job" '.payload.jobs[] | select(.declarationKey == $d.declarationKey)
     | select(.schedule == $d.schedule and .payload.message == $d.payload.message and .sessionTarget == $d.sessionTarget
              and .payload.timeoutSeconds == $d.payload.timeoutSeconds
              and .delivery.mode == $d.delivery.mode and .enabled == $d.enabled)' <<<"$crons" >/dev/null 2>&1; then
  echo "night job night-mail-check exists ($(jq -r .schedule.expr <<<"$job"))"
else
  rpc cron.add "$job" | jq -re 'select(.ok) | (.payload.job // .payload) | "night job \(.name) set, schedule \(.schedule.expr)"' \
    || { echo "night job not set"; exit 1; }
fi
echo "openshell: sandbox $SBX ready, sign-in https://$UI_HOST (gitops/envs/assistant-secured)"
