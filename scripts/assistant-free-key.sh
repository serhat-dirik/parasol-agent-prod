#!/usr/bin/env bash
# assistant-free-key.sh [ensure|rotate] : the unsecured assistant's model key (Showcase 4, parasol-assistant-free).
# A MaaS API key named parasol-assistant-free on subscription parasol-tier-assistant-free (gitops/platform/maas-tiers,
# 5M tokens a day), valid 7 days, minted in the cluster (scripts/maas-api-keys.sh). It is stored only in Secret
# parasol-assistant-free/assistant-model: MAAS_API_KEY, MAAS_KEY_ID and MODEL (the subscription's model, the MaaS
# object name the gateway path and the requests carry). The value is never printed.
#   ensure (default; bootstrap.sh)  mint only when the Secret holds no active key; then restart the assistant if it runs
#   rotate (scripts/reset.sh)       always mint; the caller restarts the assistant (reset: assistant-night-job.sh forget)
# Every other active key named parasol-assistant-free is revoked afterwards.
set -euo pipefail
MODE="${1:-ensure}"
case "$MODE" in ensure|rotate) ;; *) echo "usage: $0 [ensure|rotate]"; exit 2;; esac
REPO="$(cd "$(dirname "$0")/.." && pwd)"
FNS=parasol-assistant-free SUB=parasol-tier-assistant-free
. "$REPO/scripts/maas-api-keys.sh"
KEY_NAME=parasol-assistant-free KEY_SUB=$SUB KEY_TTL=7d KEY_DESC="unsecured personal assistant (Showcase 4)" KEY_POD="" ORPHAN_KEY=""
cleanup() {
  # a key minted but not stored in the Secret is revoked; the mint pod goes
  [ -z "$ORPHAN_KEY" ] || maas revoke "$ORPHAN_KEY" || echo "COULD NOT REVOKE MaaS key $ORPHAN_KEY: revoke it (DELETE /maas-api/v1/api-keys/$ORPHAN_KEY)"
  [ -z "$KEY_POD" ] || oc -n "$NS_T" delete pod "$KEY_POD" --wait=false >/dev/null 2>&1 || true
}
trap cleanup EXIT

MODEL="$(oc get maassubscription "$SUB" -n models-as-a-service -o jsonpath='{.spec.modelRefs[0].name}')"
[ -n "$MODEL" ] || { echo "subscription $SUB has no model (gitops/platform/maas-tiers, bootstrap.sh step 9)"; exit 1; }
oc get ns "$FNS" >/dev/null 2>&1 || oc create ns "$FNS" >/dev/null
maas_pod "assistant-free-key-$RANDOM"
have="$(oc get secret assistant-model -n "$FNS" -o jsonpath='{.data.MAAS_KEY_ID}' 2>/dev/null | base64 -d || true)"
if [ "$MODE" = ensure ] && [ -n "$have" ] && maas active | grep -qx "$have" \
   && [ "$(oc get secret assistant-model -n "$FNS" -o jsonpath='{.data.MODEL}' | base64 -d)" = "$MODEL" ]; then
  echo "MaaS key $have ($KEY_NAME, $SUB) active in $FNS/assistant-model: kept"; exit 0
fi
read -r new_id key < <(maas mint) || true
[[ "${key:-}" == sk-* ]] || { echo "MaaS did not return a key on $SUB"; exit 1; }
ORPHAN_KEY="$new_id"
# a new Secret, not an apply: no last-applied annotation with the value, and no key of an earlier layout stays
oc -n "$FNS" delete secret assistant-model --ignore-not-found >/dev/null
printf '%s' "$key" | oc -n "$FNS" create secret generic assistant-model --from-file=MAAS_API_KEY=/dev/stdin \
  --from-literal=MAAS_KEY_ID="$new_id" --from-literal=MODEL="$MODEL" >/dev/null
unset key
ORPHAN_KEY=""
echo "MaaS key $new_id ($KEY_NAME, $SUB, $MODEL, 7 days) in $FNS/assistant-model"
maas revoke-other "$new_id"
if [ "$MODE" = ensure ] && oc get deploy assistant-marcus -n "$FNS" >/dev/null 2>&1; then
  oc rollout restart deploy/assistant-marcus -n "$FNS" >/dev/null
  oc rollout status deploy/assistant-marcus -n "$FNS" --timeout=300s >/dev/null && echo "assistant-marcus restarted on the new key"
fi
