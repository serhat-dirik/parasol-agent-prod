#!/usr/bin/env bash
# Idempotent: the agents' own identities in realm 'parasol' (secured path).
#  - identity provider 'openshift-sa' (type Kubernetes): Keycloak trusts this cluster's service-account
#    tokens as client assertions (federated client authentication, no client secret anywhere)
#  - confidential clients parasol-claims-agent (the portal's claims assistant) and parasol-fraud-agent
#    (the fraud-check agent). Each authenticates with its pod's projected ServiceAccount token
#    (subject system:serviceaccount:parasol-secured:<sa>) and may only do standard token exchange:
#    it swaps the user's token for one with sub = the user, azp = the agent.
#  - group fraud-reviewers (read-only claims-db roles) holding the fraud agent's own service-account user: its token
#    without a user (fraud review opened by the mail guardrail) reads claims as itself
#  - the agent CEILING: fullScopeAllowed=false + client scope mappings, so an exchanged token carries
#    only the tool roles that are BOTH the user's AND inside the agent's scope
#  - audience mappers so a portal login token can be exchanged by the claims agent, and the claims
#    agent's token by the fraud agent (agent-to-agent)
#  - public client parasol-demo-cli: the headless persona logins of the scripts (scripts/token.sh), direct
#    grants only (no browser flow), so the portal client parasol-portal stays browser-only
#  - agent tokens live 5 min (access.token.lifespan 300): once an operator switches an agent off
#    (scripts/agent-switch.sh), any token it obtained earlier stops working within 5 minutes
#  - realm events on (TOKEN_EXCHANGE etc.), so Keycloak > Events shows user + client per exchange
#  - realm frontendUrl = the public sso URL: the issuer stays public when secured pods call Keycloak in-cluster
#  - removes the retired 'parasol-agent' (password-grant service identity) and unused 'mcp-gateway' clients
#  - no anonymous client registration (Trusted Hosts policy without hosts), so nobody can register an agent-* client
#  - personal assistants (agent-<owner>, created by scripts/assistant-provision.sh): identity provider 'spiffe'
#    (SPIRE, trust domain parasol-demo) for their sandboxes' SPIFFE IDs; realm role agent-ceiling synced from
#    gitops/platform/keycloak/realm-import.yaml (exactly its composites); the data groups marked there with
#    agent-ceiling=true; group 'agents'; user-profile attributes type and owner (admin-only) and agent_tools (the
#    owner's ticks, user-editable checkboxes in the Account Console, options = the ceiling's tools)
#  - openshell-provisioner: OpenShell gateway admin (client role openshell-cli:openshell-admin) for the assistant
#    provisioning, authenticated by ServiceAccount openshell/openshell-provisioner (scripts/openshell-login.sh)
# Mirrored into gitops/platform/keycloak/realm-import.yaml. Nothing secret is created or printed.
set -euo pipefail

# shellcheck source=keycloak-admin.sh
. "$(dirname "$0")/keycloak-admin.sh"   # KC_USER / KC_PASS

DOMAIN="$(oc get ingresses.config/cluster -o jsonpath='{.spec.domain}')"
KC="https://sso.${DOMAIN}"
API="$KC/admin/realms/parasol"
NS=parasol-secured
SA_ISSUER="$(oc get authentication cluster -o jsonpath='{.spec.serviceAccountIssuer}')"
SA_ISSUER="${SA_ISSUER:-https://kubernetes.default.svc}"

# The master realm's admin token lives about a minute and this script runs longer: kc() takes a new one after 45 s.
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

# --- realm frontend URL: tokens keep the public issuer when secured workloads call Keycloak in-cluster ---
kc -X PUT "$API" -d "$(jq -nc --arg u "$KC" '{attributes:{frontendUrl:$u}}')" -o /dev/null -w "realm frontendUrl $KC http=%{http_code}\n"

# --- identity provider: this cluster's service accounts ---
IDP="$(jq -nc --arg iss "$SA_ISSUER" '{alias:"openshift-sa",displayName:"OpenShift service accounts",
  providerId:"kubernetes",enabled:true,hideOnLogin:true,config:{issuer:$iss}}')"
if kc -o /dev/null -w '%{http_code}' "$API/identity-provider/instances/openshift-sa" | grep -q 200; then
  kc -X PUT "$API/identity-provider/instances/openshift-sa" -d "$IDP" -o /dev/null -w "idp openshift-sa update http=%{http_code}\n"
else
  kc -X POST "$API/identity-provider/instances" -d "$IDP" -o /dev/null -w "idp openshift-sa create http=%{http_code}\n"
fi

# --- agent clients ---
agent() {  # $1 clientId  $2 service account  $3 display name  $4 default client scopes (JSON array)
  local json uuid
  json="$(jq -nc --arg cid "$1" --arg name "$3" --arg sub "system:serviceaccount:$NS:$2" --argjson scopes "$4" '{
    clientId:$cid, name:$name, enabled:true, protocol:"openid-connect", publicClient:false,
    clientAuthenticatorType:"federated-jwt", serviceAccountsEnabled:true,
    standardFlowEnabled:false, implicitFlowEnabled:false, directAccessGrantsEnabled:false,
    fullScopeAllowed:false,
    attributes:{"standard.token.exchange.enabled":"true",
      "jwt.credential.issuer":"openshift-sa", "jwt.credential.sub":$sub,
      "access.token.lifespan":"300"},
    defaultClientScopes:$scopes, optionalClientScopes:[]}')"
  uuid="$(cuuid "$1")"
  if [ -z "$uuid" ]; then
    kc -X POST "$API/clients" -d "$json" -o /dev/null -w "client $1 create http=%{http_code}\n"
  else
    kc -X PUT "$API/clients/$uuid" -d "$json" -o /dev/null -w "client $1 update http=%{http_code}\n"
  fi
}
# both agents' tokens carry the user's groups: the knowledge base decides which documents they may read,
# claims-db which claim records (claims-managers: all; everyone else: the claims assigned to them)
agent parasol-claims-agent claims-agent "Parasol claims assistant (agent identity)" '["basic","roles","profile","groups"]'
agent parasol-fraud-agent fraud-agent "Parasol fraud-check agent (agent identity)" '["basic","roles","profile","groups"]'
# an update (PUT) ignores defaultClientScopes: attach the groups scope explicitly (idempotent)
GSID="$(kc "$API/client-scopes" | jq -r '.[] | select(.name=="groups") | .id')"
[ -n "$GSID" ] || { echo "client scope groups not found"; exit 1; }
for c in parasol-claims-agent parasol-fraud-agent; do
  kc -X PUT "$API/clients/$(cuuid $c)/default-client-scopes/$GSID" -o /dev/null -w "$c default scope groups http=%{http_code}\n"
done

# --- headless persona logins for the scripts: public, password grant only, no browser flow ---
DEMO_CLI="$(jq -nc '{clientId:"parasol-demo-cli", name:"Parasol demo scripts (headless persona login)",
  enabled:true, protocol:"openid-connect", publicClient:true,
  standardFlowEnabled:false, implicitFlowEnabled:false, directAccessGrantsEnabled:true,
  serviceAccountsEnabled:false, fullScopeAllowed:true,
  defaultClientScopes:["basic","roles","profile","email"], optionalClientScopes:["groups"]}')"
u="$(cuuid parasol-demo-cli)"
if [ -z "$u" ]; then
  kc -X POST "$API/clients" -d "$DEMO_CLI" -o /dev/null -w "client parasol-demo-cli create http=%{http_code}\n"
else
  kc -X PUT "$API/clients/$u" -d "$DEMO_CLI" -o /dev/null -w "client parasol-demo-cli update http=%{http_code}\n"
fi

# --- sign-in to Marcus's unsecured assistant (parasol-assistant-free, oauth2-proxy sidecar): public, PKCE S256, one
# exact redirect URI. Like assistant-ui-<owner> (scripts/assistant-provision.sh) not mirrored in realm-import.yaml.
FREE_UI="$(jq -nc --arg r "https://assistant-marcus-free.$DOMAIN/oauth2/callback" '{clientId:"assistant-ui-marcus-free",
  name:"Sign-in to the unsecured personal assistant of marcus", enabled:true, protocol:"openid-connect",
  publicClient:true, standardFlowEnabled:true, implicitFlowEnabled:false, directAccessGrantsEnabled:false,
  serviceAccountsEnabled:false, frontchannelLogout:false, redirectUris:[$r], webOrigins:[],
  attributes:{"pkce.code.challenge.method":"S256", "oauth2.device.authorization.grant.enabled":"false"}}')"
u="$(cuuid assistant-ui-marcus-free)"
if [ -z "$u" ]; then
  kc -X POST "$API/clients" -d "$FREE_UI" -o /dev/null -w "client assistant-ui-marcus-free create http=%{http_code}\n"
else
  kc -X PUT "$API/clients/$u" -d "$FREE_UI" -o /dev/null -w "client assistant-ui-marcus-free update http=%{http_code}\n"
fi

# --- two-stage approval (claims-db approve_claim / release_payment) and assignment (list_adjusters / assign_claim):
# the roles, and which group holds them. adjusters approve claims; claims-managers approve, release payments and
# assign claims; nobody keeps approve_payout (the one-step payout, refused by claims-db in secured anyway).
CDB="$(cuuid parasol-secured/claims-db)"
for r in tool:approve_claim tool:release_payment tool:list_adjusters tool:assign_claim; do
  kc -o /dev/null -w '%{http_code}' "$API/clients/$CDB/roles/$(jq -rn --arg r "$r" '$r|@uri')" | grep -q 200 || \
    kc -X POST "$API/clients/$CDB/roles" -d "$(jq -nc --arg r "$r" '{name:$r, clientRole:true}')" -o /dev/null \
      -w "role $r create http=%{http_code}\n"
done
group_roles() {  # $1 group  $2 add|remove  rest = claims-db role names
  local g op gid body
  g="$1"; op="$2"; shift 2
  gid="$(kc -G "$API/groups" --data-urlencode "search=$g" --data-urlencode exact=true | jq -r --arg g "$g" '.[]|select(.name==$g)|.id' | head -1)"
  [ -n "$gid" ] || { echo "group $g not found"; return 1; }
  body="$(for r in "$@"; do kc "$API/clients/$CDB/roles/$(jq -rn --arg r "$r" '$r|@uri')"; done | jq -s -c 'map(select(.id))')"
  [ "$body" != "[]" ] || return 0
  kc -X "$([ "$op" = add ] && echo POST || echo DELETE)" "$API/groups/$gid/role-mappings/clients/$CDB" -d "$body" \
    -o /dev/null -w "group $g $op $* http=%{http_code}\n"
}
group_roles adjusters add tool:approve_claim
group_roles claims-managers add tool:approve_claim tool:release_payment tool:list_adjusters tool:assign_claim
group_roles claims-managers remove tool:approve_payout

# --- fraud-reviewers: the fraud agent acting as itself (no user: the mail guardrail's fraud review). Its service-account
#     user reads claims (claims-db RecordAccess: group fraud-reviewers reads every claim); its ceiling keeps it read-only. ---
kc -X POST "$API/groups" -d '{"name":"fraud-reviewers"}' -o /dev/null -w "group fraud-reviewers http=%{http_code} (409 = exists)\n"
group_roles fraud-reviewers add tool:get_claim tool:get_claim_history tool:get_claim_documents
FRG="$(kc -G "$API/groups" --data-urlencode search=fraud-reviewers --data-urlencode exact=true | jq -r '.[]|select(.name=="fraud-reviewers")|.id' | head -1)"
FSA="$(kc "$API/clients/$(cuuid parasol-fraud-agent)/service-account-user" | jq -r .id)"
kc -X PUT "$API/users/$FSA/groups/$FRG" -o /dev/null -w "service-account-parasol-fraud-agent in group fraud-reviewers http=%{http_code}\n"

# --- ceilings: exactly these tool roles, nothing else (extra mappings are removed) ---
ceiling() {  # $1 agent clientId  $2 tool clientId  rest = role names
  local agent="$1" tool="$2"; shift 2
  local au tu want have
  au="$(cuuid "$agent")"; tu="$(cuuid "$tool")"
  [ -n "$au" ] && [ -n "$tu" ] || { echo "client $agent or $tool not found"; exit 1; }
  have="$(kc "$API/clients/$au/scope-mappings/clients/$tu")"
  [ "$(echo "$have" | jq length)" = 0 ] || kc -X DELETE "$API/clients/$au/scope-mappings/clients/$tu" -d "$have" -o /dev/null
  [ $# -gt 0 ] || { echo "ceiling $agent -> $tool: none"; return; }
  want="$(for r in "$@"; do kc "$API/clients/$tu/roles/$(jq -rn --arg r "$r" '$r|@uri')"; done | jq -s -c .)"
  kc -X POST "$API/clients/$au/scope-mappings/clients/$tu" -d "$want" -o /dev/null \
    -w "ceiling $agent -> $tool: $* http=%{http_code}\n"
}
ceiling parasol-claims-agent parasol-secured/claims-db \
  tool:get_claim tool:list_claims_by_status tool:get_claim_history tool:get_claim_documents \
  tool:approve_claim tool:release_payment tool:list_adjusters tool:assign_claim
ceiling parasol-claims-agent parasol-secured/policy-docs tool:search_policies tool:get_policy tool:list_policies
ceiling parasol-claims-agent parasol-secured/fraud-check tool:fraud_check
ceiling parasol-claims-agent parasol-secured/knowledge-base tool:search_knowledge
ceiling parasol-claims-agent parasol-secured/currency-converter tool:convert_currency
ceiling parasol-fraud-agent parasol-secured/claims-db tool:get_claim tool:get_claim_history tool:get_claim_documents
ceiling parasol-fraud-agent parasol-secured/policy-docs
ceiling parasol-fraud-agent parasol-secured/fraud-check
ceiling parasol-fraud-agent parasol-secured/knowledge-base
ceiling parasol-fraud-agent parasol-secured/currency-converter

# --- personal assistants: SPIFFE identity provider, agent ceiling, data groups, group agents, owner's ticks ---
SPIFFE_IDP="$(jq -nc --arg b "https://oidc-discovery.$DOMAIN/keys" '{alias:"spiffe",
  displayName:"SPIFFE workload identities (SPIRE, trust domain parasol-demo)",providerId:"spiffe",enabled:true,
  hideOnLogin:true,config:{trustDomain:"spiffe://parasol-demo",bundleEndpoint:$b}}')"
if kc -o /dev/null -w '%{http_code}' "$API/identity-provider/instances/spiffe" | grep -q 200; then
  kc -X PUT "$API/identity-provider/instances/spiffe" -d "$SPIFFE_IDP" -o /dev/null -w "idp spiffe update http=%{http_code}\n"
else  # needs Keycloak feature spiffe (scripts/keycloak-agent-image.sh)
  kc -X POST "$API/identity-provider/instances" -d "$SPIFFE_IDP" -o /dev/null -w "idp spiffe create http=%{http_code}\n"
fi
REALM_FILE="$(dirname "$0")/../gitops/platform/keycloak/realm-import.yaml"
if [ -z "$(kc "$API/components?type=org.keycloak.services.clientregistration.policy.ClientRegistrationPolicy" \
  | jq -r '.[] | select(.providerId=="trusted-hosts" and .subType=="anonymous") | .id')" ]; then
  kc -X POST "$API/components" -d "$(jq -nc '{name:"Trusted Hosts", providerId:"trusted-hosts", subType:"anonymous",
    providerType:"org.keycloak.services.clientregistration.policy.ClientRegistrationPolicy",
    config:{"host-sending-registration-request-must-match":["true"],"client-uris-must-match":["true"]}}')" \
    -o /dev/null -w "anonymous client registration: Trusted Hosts policy (no hosts) http=%{http_code}\n"
else echo "anonymous client registration: Trusted Hosts policy present"; fi
realm_json() { python3 -c 'import json,sys,yaml; print(json.dumps(yaml.safe_load(open(sys.argv[1]))["spec"]["realm"]))' "$REALM_FILE"; }
kc -X POST "$API/roles" -d '{"name":"agent-ceiling"}' -o /dev/null -w "role agent-ceiling http=%{http_code} (409 = exists)\n"
kc -X PUT "$API/roles/agent-ceiling" -d "$(realm_json | jq -c '.roles.realm[] | select(.name=="agent-ceiling") | {name,description}')" \
  -o /dev/null -w "role agent-ceiling description http=%{http_code}\n"
want="$(realm_json | jq -r '.roles.realm[] | select(.name=="agent-ceiling") | .composites.client | to_entries[] | .key as $c | .value[] | "\($c) \(.)"' \
  | while read -r c r; do kc "$API/clients/$(cuuid "$c")/roles/$(jq -rn --arg r "$r" '$r|@uri')"; done | jq -s -c 'map(select(.id))')"
have="$(kc "$API/roles/agent-ceiling/composites")"
extra="$(jq -nc --argjson h "$have" --argjson w "$want" '[$h[] | select(.id as $i | $w | map(.id) | index($i) | not)]')"
[ "$extra" = "[]" ] || kc -X DELETE "$API/roles/agent-ceiling/composites" -d "$extra" -o /dev/null -w "agent-ceiling remove $(jq -r 'map(.name)|join(" ")' <<<"$extra") http=%{http_code}\n"
kc -X POST "$API/roles/agent-ceiling/composites" -d "$want" -o /dev/null -w "agent-ceiling = $(jq -r 'map(.name)|join(" ")' <<<"$want") http=%{http_code}\n"
for g in $(realm_json | jq -r '.groups[] | select(.attributes["agent-ceiling"] == ["true"]) | .name'); do
  gid="$(kc -G "$API/groups" --data-urlencode "search=$g" --data-urlencode exact=true | jq -r --arg g "$g" '.[]|select(.name==$g)|.id' | head -1)"
  [ -n "$gid" ] || { echo "group $g not found"; continue; }
  kc "$API/groups/$gid" | jq -c '.attributes["agent-ceiling"]=["true"]' | kc -X PUT "$API/groups/$gid" -d @- -o /dev/null -w "group $g agent-ceiling=true http=%{http_code}\n"
done
kc -X POST "$API/groups" -d '{"name":"agents"}' -o /dev/null -w "group agents http=%{http_code} (409 = exists)\n"
TOOLS="$(kc "$API/roles/agent-ceiling/composites" | jq -c '[.[].name | select(startswith("tool:")) | ltrimstr("tool:")] | unique')"
# Names and email are admin-only: claims-db matches a claim's adjuster by the token's name (and an agent's owner_name), so
# a user must not rename herself into a colleague's claims from the Account Console.
kc "$API/users/profile" | jq -c --argjson tools "$TOOLS" '.attributes |= ([.[] | select(.name | IN("type","owner","agent_tools") | not)
  | if (.name | IN("username","email","firstName","lastName")) then .permissions.edit = ["admin"] else . end] + [
  {name:"type", displayName:"Principal type", multivalued:false, permissions:{view:["admin"],edit:["admin"]}},
  {name:"owner", displayName:"Agent owner (username)", multivalued:false, permissions:{view:["admin"],edit:["admin"]}},
  {name:"agent_tools", displayName:"Tools my assistant may use", multivalued:true,
   permissions:{view:["admin","user"],edit:["admin","user"]}, annotations:{inputType:"multiselect-checkboxes"},
   validations:{options:{options:$tools}}}])' \
  | kc -X PUT "$API/users/profile" -d @- -o /dev/null -w "user profile: names/email admin-only, type/owner/agent_tools (options $(jq -r 'join(" ")' <<<"$TOOLS")) http=%{http_code}\n"
# ticks outside the ceiling (a tool taken out of it) are dropped, else the owner could no longer save the form
kc "$API/users?briefRepresentation=false&max=1000" | jq -c --argjson tools "$TOOLS" '.[] | select(.attributes.agent_tools // [] | any(IN($tools[]) | not))' \
  | while read -r u; do
      kc -X PUT "$API/users/$(jq -r .id <<<"$u")" -d "$(jq -c --argjson tools "$TOOLS" '.attributes.agent_tools |= map(select(IN($tools[])))' <<<"$u")" \
        -o /dev/null -w "$(jq -r .username <<<"$u") agent_tools: dropped $(jq -r --argjson tools "$TOOLS" '[.attributes.agent_tools[] | select(IN($tools[]) | not)] | join(" ")' <<<"$u") http=%{http_code}\n"
    done

# --- OpenShell admins without a browser and without a secret: openshell-provisioner, the admin identity of
#     scripts/assistant-provision.sh (ServiceAccount openshell/openshell-provisioner; only cluster admins mint tokens
#     there), and assistant-ops, the runner that does Showcase 4's admin steps for the Showroom Terminal (ServiceAccount
#     parasol-assistant-ops/assistant-ops, gitops/envs/assistant-ops). Each authenticates with a short-lived token of
#     its ServiceAccount (federated-jwt, subject pinned) and gets client role openshell-cli:openshell-admin (the role the
#     gateway checks) and audience openshell-cli. Tokens live 20 minutes; there is no refresh token:
#     scripts/openshell-login.sh takes a new one. ---
osh_admin_client() {  # osh_admin_client <clientId> <name> <ServiceAccount subject>
  local id="$1" json cid sa
  json="$(jq -nc --arg id "$id" --arg name "$2" --arg sub "$3" '{clientId:$id, name:$name,
    enabled:true, protocol:"openid-connect", publicClient:false, clientAuthenticatorType:"federated-jwt",
    serviceAccountsEnabled:true, standardFlowEnabled:false, implicitFlowEnabled:false, directAccessGrantsEnabled:false,
    fullScopeAllowed:false,
    attributes:{"jwt.credential.issuer":"openshift-sa", "jwt.credential.sub":$sub,
      "access.token.lifespan":"1200", "standard.token.exchange.enabled":"false"},
    defaultClientScopes:["basic","roles"], optionalClientScopes:[]}')"
  cid="$(cuuid "$id")"
  if [ -z "$cid" ]; then
    kc -X POST "$API/clients" -d "$json" -o /dev/null -w "client $id create http=%{http_code}\n"
    cid="$(cuuid "$id")"
  else
    kc -X PUT "$API/clients/$cid" -d "$json" -o /dev/null -w "client $id update http=%{http_code}\n"
  fi
  kc "$API/clients/$cid/protocol-mappers/models" | jq -e '.[] | select(.name=="audience-openshell-cli")' >/dev/null \
    || kc -X POST "$API/clients/$cid/protocol-mappers/models" -d '{"name":"audience-openshell-cli","protocol":"openid-connect",
      "protocolMapper":"oidc-audience-mapper","config":{"included.client.audience":"openshell-cli","access.token.claim":"true",
      "id.token.claim":"false","introspection.token.claim":"true"}}' -o /dev/null -w "$id audience openshell-cli http=%{http_code}\n"
  sa="$(kc "$API/clients/$cid/service-account-user" | jq -r .id)"
  kc -X POST "$API/users/$sa/role-mappings/clients/$OCID" -d "$OA" -o /dev/null -w "$id -> openshell-cli:openshell-admin http=%{http_code}\n"
  kc -X POST "$API/clients/$cid/scope-mappings/clients/$OCID" -d "$OA" -o /dev/null -w "$id scope openshell-cli:openshell-admin http=%{http_code}\n"
}
OCID="$(cuuid openshell-cli)"
if [ -n "$OCID" ]; then
  OA="$(kc "$API/clients/$OCID/roles/openshell-admin" | jq -c '[.]')"
  osh_admin_client openshell-provisioner "OpenShell gateway admin for assistant provisioning" \
    system:serviceaccount:openshell:openshell-provisioner
  osh_admin_client assistant-ops "OpenShell gateway admin for the Showroom Terminal's Showcase 4 steps" \
    system:serviceaccount:parasol-assistant-ops:assistant-ops
else
  echo "client openshell-cli missing (scripts/portal-users.sh): openshell-provisioner and assistant-ops not created"
fi

# --- audience mappers: who may exchange whose token ---
audience() {  # $1 client that issues/receives the token  $2 audience client added to it
  local u name
  u="$(cuuid "$1")"; name="audience-$2"
  [ -n "$u" ] || { echo "client $1 not found"; exit 1; }
  if kc "$API/clients/$u/protocol-mappers/models" | jq -e --arg n "$name" '.[]|select(.name==$n)' >/dev/null; then
    echo "mapper $1/$name exists"; return
  fi
  kc -X POST "$API/clients/$u/protocol-mappers/models" -d "$(jq -nc --arg n "$name" --arg a "$2" '{name:$n,
    protocol:"openid-connect",protocolMapper:"oidc-audience-mapper",
    config:{"included.client.audience":$a,"access.token.claim":"true","id.token.claim":"false","introspection.token.claim":"true"}}')" \
    -o /dev/null -w "mapper $1/$name http=%{http_code}\n"
}
audience parasol-portal parasol-claims-agent
audience parasol-demo-cli parasol-claims-agent
audience parasol-claims-agent parasol-fraud-agent

# --- realm events: token exchanges (and logins) with user + client on Keycloak > Events ---
kc -X PUT "$API/events/config" -d '{"eventsEnabled":true,"eventsExpiration":604800,"eventsListeners":["jboss-logging"],
  "enabledEventTypes":["TOKEN_EXCHANGE","TOKEN_EXCHANGE_ERROR","LOGIN","LOGIN_ERROR","CODE_TO_TOKEN","CODE_TO_TOKEN_ERROR","CLIENT_LOGIN","CLIENT_LOGIN_ERROR","LOGOUT"],
  "adminEventsEnabled":false}' -o /dev/null -w "realm events http=%{http_code}\n"

# --- retired identities ---
for c in parasol-agent mcp-gateway; do
  u="$(cuuid "$c")"
  [ -z "$u" ] || kc -X DELETE "$API/clients/$u" -o /dev/null -w "delete client $c http=%{http_code}\n"
done
echo "DONE"
