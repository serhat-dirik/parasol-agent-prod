#!/usr/bin/env bash
# Idempotent: add the 'contractors' group and the 'nina.contractor' user to realm 'parasol' (the
# night-shift login: an outsourced contractor on the employee claims portal). Contractors get READ-ONLY
# claim and policy tools; no approve_payout and no fraud_check, so those are a 403 by least privilege.
# Password equals the username. Also removes the retired 'tom.becker' user and 'policyholders' group.
# KeycloakRealmImport only creates; the realm already exists, so changes go through the admin REST API
# and are mirrored into gitops/platform/keycloak/realm-import.yaml.
set -euo pipefail

# shellcheck source=keycloak-admin.sh
. "$(dirname "$0")/keycloak-admin.sh"   # KC_USER / KC_PASS

DOMAIN="$(oc get ingresses.config/cluster -o jsonpath='{.spec.domain}')"
KC="https://sso.${DOMAIN}"
REALM=parasol
API="$KC/admin/realms/$REALM"

TOKEN="$(curl -sk "$KC/realms/master/protocol/openid-connect/token" \
  -d grant_type=password -d client_id=admin-cli \
  --data-urlencode "username=$KC_USER" --data-urlencode "password=$KC_PASS" \
  | jq -r .access_token)"
[ -n "$TOKEN" ] && [ "$TOKEN" != null ] || { echo "failed to get admin token"; exit 1; }
AUTH=(-H "Authorization: Bearer $TOKEN")

group_id() { curl -sk "${AUTH[@]}" -G "$API/groups" --data-urlencode "search=$1" | jq -r ".[] | select(.name==\"$1\") | .id" | head -1; }
user_id()  { curl -sk "${AUTH[@]}" "$API/users?username=$1&exact=true" | jq -r '.[0].id // empty'; }

# --- retire the old policyholder persona ---
OLD_UID="$(user_id tom.becker)"
[ -z "$OLD_UID" ] || curl -sk "${AUTH[@]}" -X DELETE "$API/users/$OLD_UID" -o /dev/null -w "delete user tom.becker http=%{http_code}\n"
OLD_GID="$(group_id policyholders)"
[ -z "$OLD_GID" ] || curl -sk "${AUTH[@]}" -X DELETE "$API/groups/$OLD_GID" -o /dev/null -w "delete group policyholders http=%{http_code}\n"

# --- group: contractors ---
GID="$(group_id contractors)"
if [ -z "$GID" ]; then
  curl -sk "${AUTH[@]}" -X POST "$API/groups" -H 'Content-Type: application/json' -d '{"name":"contractors"}' \
    -o /dev/null -w "create group contractors http=%{http_code}\n"
  GID="$(group_id contractors)"
else
  echo "group contractors exists ($GID)"
fi
[ -n "$GID" ] || { echo "missing group id"; exit 1; }

# --- read-only client roles for contractors ---
grant() {  # $1 = clientId, rest = role names
  local client="$1"; shift
  local cuuid roles
  cuuid="$(curl -sk "${AUTH[@]}" -G "$API/clients" --data-urlencode "clientId=$client" | jq -r '.[0].id // empty')"
  [ -n "$cuuid" ] || { echo "client $client not found"; exit 1; }
  roles="$(for r in "$@"; do curl -sk "${AUTH[@]}" "$API/clients/$cuuid/roles/$(jq -rn --arg r "$r" '$r|@uri')"; done | jq -s -c .)"
  curl -sk "${AUTH[@]}" -X POST "$API/groups/$GID/role-mappings/clients/$cuuid" -H 'Content-Type: application/json' \
    -d "$roles" -o /dev/null -w "grant $client http=%{http_code}\n"
}
grant parasol-secured/claims-db tool:get_claim tool:list_claims_by_status tool:get_claim_history tool:get_claim_documents
grant parasol-secured/policy-docs tool:search_policies tool:get_policy tool:list_policies

# --- user: nina.contractor ---
UID_="$(user_id nina.contractor)"
if [ -z "$UID_" ]; then
  curl -sk "${AUTH[@]}" -X POST "$API/users" -H 'Content-Type: application/json' -d '{
    "username":"nina.contractor","enabled":true,"emailVerified":true,
    "firstName":"Nina","lastName":"Patel","email":"nina.contractor@parasol.example",
    "credentials":[{"type":"password","value":"nina.contractor","temporary":false}],
    "requiredActions":[]}' -o /dev/null -w "create user nina.contractor http=%{http_code}\n"
  UID_="$(user_id nina.contractor)"
else
  echo "user nina.contractor exists ($UID_)"
fi
[ -n "$UID_" ] || { echo "missing user id"; exit 1; }

curl -sk "${AUTH[@]}" -X PUT "$API/users/$UID_/groups/$GID" -o /dev/null -w "join nina.contractor to contractors http=%{http_code}\n"

# --- user: admin (password admin) -- administrator of realm 'parasol' only (realm-management:realm-admin).
# For the Keycloak tab: sign in at https://sso.apps.<domain>/admin/parasol/console/ . Demo-only credentials,
# like the personas; it has no rights in the lab's master realm or any other realm.
AID="$(user_id admin)"
if [ -z "$AID" ]; then
  curl -sk "${AUTH[@]}" -X POST "$API/users" -H 'Content-Type: application/json' -d '{
    "username":"admin","enabled":true,"emailVerified":true,
    "firstName":"Parasol","lastName":"Admin","email":"admin@parasol.example",
    "credentials":[{"type":"password","value":"admin","temporary":false}],
    "requiredActions":[]}' -o /dev/null -w "create user admin http=%{http_code}\n"
  AID="$(user_id admin)"
else
  echo "user admin exists ($AID)"
fi
RM="$(curl -sk "${AUTH[@]}" -G "$API/clients" --data-urlencode "clientId=realm-management" | jq -r '.[0].id // empty')"
RA="$(curl -sk "${AUTH[@]}" "$API/clients/$RM/roles/realm-admin")"
curl -sk "${AUTH[@]}" -X POST "$API/users/$AID/role-mappings/clients/$RM" -H 'Content-Type: application/json' \
  -d "[$RA]" -o /dev/null -w "admin -> realm-management:realm-admin http=%{http_code}\n"

# The realm import leaves the built-in security-admin-console client with no default scopes, so its
# ID token has no name and the console header reads "Anonymous". Attach the realm's defaults.
SAC="$(curl -sk "${AUTH[@]}" -G "$API/clients" --data-urlencode "clientId=security-admin-console" | jq -r '.[0].id // empty')"
for s in basic profile email roles; do
  SID="$(curl -sk "${AUTH[@]}" "$API/client-scopes" | jq -r --arg s "$s" '.[] | select(.name==$s) | .id')"
  curl -sk "${AUTH[@]}" -X PUT "$API/clients/$SAC/default-client-scopes/$SID" -o /dev/null \
    -w "security-admin-console scope $s http=%{http_code}\n"
done
# --- OpenShell CLI sign-in (gateway OIDC, gitops/platform/openshell/values.yaml) -----------------------------------
# Public client openshell-cli: browser login with PKCE S256 on a loopback callback, or the device grant; no secret.
# Access tokens carry aud=openshell-cli; the gateway gives admin access to client role openshell-admin (held by the
# realm admin) and user access to openshell-user (held by nobody): personas sign in but are refused.
OCID="$(curl -sk "${AUTH[@]}" -G "$API/clients" --data-urlencode "clientId=openshell-cli" | jq -r '.[0].id // empty')"
if [ -z "$OCID" ]; then
  curl -sk "${AUTH[@]}" -X POST "$API/clients" -H 'Content-Type: application/json' -d '{
    "clientId":"openshell-cli","name":"OpenShell CLI (admin)","enabled":true,"protocol":"openid-connect",
    "publicClient":true,"standardFlowEnabled":true,"directAccessGrantsEnabled":false,"serviceAccountsEnabled":false,
    "implicitFlowEnabled":false,"redirectUris":["http://127.0.0.1/*","http://localhost/*"],"webOrigins":[],
    "attributes":{"pkce.code.challenge.method":"S256","oauth2.device.authorization.grant.enabled":"true"},
    "protocolMappers":[{"name":"audience-openshell-cli","protocol":"openid-connect","protocolMapper":"oidc-audience-mapper",
      "config":{"included.client.audience":"openshell-cli","access.token.claim":"true","id.token.claim":"false"}}]}' \
    -o /dev/null -w "create client openshell-cli http=%{http_code}\n"
  OCID="$(curl -sk "${AUTH[@]}" -G "$API/clients" --data-urlencode "clientId=openshell-cli" | jq -r '.[0].id // empty')"
else
  echo "client openshell-cli exists ($OCID)"
fi
[ -n "$OCID" ] || { echo "missing client openshell-cli"; exit 1; }
for r in openshell-admin openshell-user; do
  curl -sk "${AUTH[@]}" -X POST "$API/clients/$OCID/roles" -H 'Content-Type: application/json' -d "{\"name\":\"$r\"}" \
    -o /dev/null -w "role openshell-cli:$r http=%{http_code} (409 = exists)\n"
done
OA="$(curl -sk "${AUTH[@]}" "$API/clients/$OCID/roles/openshell-admin")"
curl -sk "${AUTH[@]}" -X POST "$API/users/$AID/role-mappings/clients/$OCID" -H 'Content-Type: application/json' \
  -d "[$OA]" -o /dev/null -w "admin -> openshell-cli:openshell-admin http=%{http_code}\n"
echo "DONE"
