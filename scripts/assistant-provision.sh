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
#  - the owner gets the realm default roles (Account Console), and the agent_tools ticks start as every ceiling tool
#    the owner holds (only when the owner has none yet)
# Needs scripts/agent-clients.sh (identity provider, ceiling, user profile) and the Keycloak image with the mapper
# (scripts/keycloak-agent-image.sh). Nothing secret is created or printed.
set -euo pipefail
OWNER="${1:?usage: $0 <owner username>}"
case "$OWNER" in *[!a-z0-9.-]*) echo "owner must be a lowercase username (a-z 0-9 . -)"; exit 2;; esac
CLIENT="agent-$OWNER"
SPIFFE_ID="spiffe://parasol-demo/ns/parasol-assistants/sandbox/$OWNER"

# shellcheck source=keycloak-admin.sh
. "$(dirname "$0")/keycloak-admin.sh"   # KC_USER / KC_PASS

DOMAIN="$(oc get ingresses.config/cluster -o jsonpath='{.spec.domain}')"
KC="https://sso.${DOMAIN}"
API="$KC/admin/realms/parasol"

# The master realm's admin token lives about a minute: kc() takes a new one after 45 s.
admin_token() {
  TOKEN="$(curl -sk "$KC/realms/master/protocol/openid-connect/token" \
    -d grant_type=password -d client_id=admin-cli \
    --data-urlencode "username=$KC_USER" --data-urlencode "password=$KC_PASS" | jq -r .access_token)"
  [ -n "$TOKEN" ] && [ "$TOKEN" != null ] || { echo "failed to get admin token"; exit 1; }
  AUTH=(-H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json')
  TOKEN_AT=$(date +%s)
}
admin_token
kc() { [ $(( $(date +%s) - TOKEN_AT )) -lt 45 ] || admin_token; curl -sk "${AUTH[@]}" "$@"; }
cuuid() { kc -G "$API/clients" --data-urlencode "clientId=$1" | jq -r '.[0].id // empty'; }

# ===== Keycloak =====
OID="$(kc -G "$API/users" --data-urlencode "username=$OWNER" --data-urlencode exact=true | jq -r '.[0].id // empty')"
[ -n "$OID" ] || { echo "user $OWNER not found in realm parasol"; exit 1; }
kc -o /dev/null -w '%{http_code}' "$API/roles/agent-ceiling" | grep -q 200 || { echo "role agent-ceiling missing: run scripts/agent-clients.sh"; exit 1; }

# --- client agent-<owner> ---
JSON="$(jq -nc --arg cid "$CLIENT" --arg o "$OWNER" --arg sub "$SPIFFE_ID" '{
  clientId:$cid, name:("Personal assistant of " + $o + " (agent identity)"), enabled:true, protocol:"openid-connect",
  publicClient:false, clientAuthenticatorType:"federated-jwt", serviceAccountsEnabled:true,
  standardFlowEnabled:false, implicitFlowEnabled:false, directAccessGrantsEnabled:false, fullScopeAllowed:false,
  attributes:{"jwt.credential.issuer":"spiffe", "jwt.credential.sub":$sub, "access.token.lifespan":"120",
    "standard.token.exchange.enabled":"false"},
  defaultClientScopes:["basic","profile"], optionalClientScopes:[]}')"
CID="$(cuuid "$CLIENT")"
if [ -z "$CID" ]; then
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

# --- the owner manages the ticks in the Account Console: needs the realm's default roles (account manage-account);
#     the demo users are imported without them ---
DR="$(kc "$API/roles/default-roles-parasol")"
kc -X POST "$API/users/$OID/role-mappings/realm" -d "[$DR]" -o /dev/null -w "$OWNER -> default-roles-parasol (Account Console) http=%{http_code}\n"

# --- the owner's initial ticks: every ceiling tool the owner holds ---
if [ "$(kc "$API/users/$OID" | jq '.attributes.agent_tools // [] | length')" = 0 ]; then
  HELD="$(kc "$API/roles/agent-ceiling/composites" | jq -r '.[] | select(.clientRole and (.name|startswith("tool:"))) | "\(.containerId) \(.name)"' \
    | while read -r c r; do
        kc "$API/users/$OID/role-mappings/clients/$c/composite" | jq -r --arg r "$r" '.[] | select(.name==$r) | .name | ltrimstr("tool:")'
      done | jq -R . | jq -s -c 'unique')"
  kc "$API/users/$OID" | jq -c --argjson t "$HELD" '.attributes = ((.attributes // {}) + {agent_tools:$t})' \
    | kc -X PUT "$API/users/$OID" -d @- -o /dev/null -w "$OWNER agent_tools = $(jq -r 'join(" ")' <<<"$HELD") http=%{http_code}\n"
else
  echo "$OWNER agent_tools kept: $(kc "$API/users/$OID" | jq -r '.attributes.agent_tools | join(" ")')"
fi
echo "keycloak: $CLIENT ready (SPIFFE ID $SPIFFE_ID)"
