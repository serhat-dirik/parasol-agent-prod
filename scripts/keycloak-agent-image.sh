#!/usr/bin/env bash
# Keycloak with the agent-effective-permissions mapper (apps/keycloak-agent-mapper), for either Keycloak this demo
# runs on: the lab's own Keycloak CR, or this demo's instance (gitops/platform/keycloak-instance, whose Application
# ignores spec.image). Idempotent:
#  1. base = the RHBK operator's RELATED_IMAGE_KEYCLOAK; build options = the Keycloak CR's (db vendor, health,
#     metrics, features + spiffe, XA), so the operator's "start --optimized" fits the image
#  2. in-cluster build (BuildConfig keycloak-agent in parasol-build, 4 to 10 min), tagged keycloak-agent:<key>, where
#     key = hash of base, options and mapper source: an unchanged input is never rebuilt
#  3. the CR gets spec.image = the built image BY DIGEST and feature spiffe (SPIFFE client authentication, preview in
#     RHBK 26.6). A changed image restarts Keycloak once: OpenShift login through Keycloak is down about a minute.
# Re-run after an RHBK operator update (new base image) or a mapper change.
set -euo pipefail
cd "$(dirname "$0")/.."
NS=keycloak BNS=parasol-build SRC=apps/keycloak-agent-mapper

CR_NAME="$(oc get keycloaks.k8s.keycloak.org -n $NS -o name | head -1)"
[ -n "$CR_NAME" ] || { echo "no Keycloak CR in namespace $NS"; exit 1; }
CR="$(oc get "$CR_NAME" -n $NS -o json)"
BASE="$(oc get csv -n $NS -o json | jq -r '[.items[] | select(.metadata.name | startswith("rhbk-operator"))
  | .spec.install.spec.deployments[].spec.template.spec.containers[].env[]? | select(.name == "RELATED_IMAGE_KEYCLOAK") | .value][0] // empty')"
[ -n "$BASE" ] || { echo "RHBK operator (RELATED_IMAGE_KEYCLOAK) not found in namespace $NS"; exit 1; }
FEATURES="$(jq -c '[.spec.features.enabled[]?] + ["spiffe"] | unique' <<<"$CR")"
OPTS="$(jq -r --argjson f "$FEATURES" '.spec as $s | [
  "--db=" + ($s.db.vendor // "dev-file"),
  "--health-enabled=true",
  "--metrics-enabled=" + ([$s.additionalOptions[]? | select(.name == "metrics-enabled") | .value][0] // "false"),
  "--features=" + ($f | join(",")),
  "--transaction-xa-enabled=" + ($s.transaction.xaEnabled // false | tostring)]
  + (if ($s.features.disabled // []) != [] then ["--features-disabled=" + ($s.features.disabled | join(","))] else [] end)
  | join(" ")' <<<"$CR")"
KEY="$( { echo "$BASE"; echo "$OPTS"; find "$SRC" -type f ! -path '*/target/*' | LC_ALL=C sort | while read -r f; do
  echo "$f"; openssl dgst -sha256 < "$f"; done; } | openssl dgst -sha256 | awk '{print substr($NF, 1, 12)}')"
TAG="keycloak-agent:$KEY"
echo "Keycloak image: base $BASE; build options: $OPTS; tag $TAG"

if ! oc get istag "$TAG" -n $BNS >/dev/null 2>&1; then
  for i in $(seq 1 45); do oc get bc keycloak-agent -n $BNS >/dev/null 2>&1 && break
    echo "$(date +%T) waiting for BuildConfig keycloak-agent from Argo ($i/45)"; sleep 20; done
  # the OpenShift builder resolves FROM from ARG defaults only: build a copy with both defaults set
  CTX="$(mktemp -d)"; trap 'rm -rf "$CTX"' EXIT
  (cd "$SRC" && tar cf - --exclude=./target .) | tar xf - -C "$CTX"
  python3 - "$CTX/Containerfile" "$BASE" "$OPTS" <<'PY'
import re, sys
p, base, opts = sys.argv[1:]
s = open(p).read()
s = re.sub(r"(?m)^ARG KEYCLOAK_IMAGE=.*$", lambda m: "ARG KEYCLOAK_IMAGE=" + base, s)
s = re.sub(r"(?m)^ARG KC_BUILD_OPTS=.*$", lambda m: 'ARG KC_BUILD_OPTS="' + opts + '"', s)
open(p, "w").write(s)
PY
  B="$(oc start-build keycloak-agent -n $BNS --from-dir="$CTX" -o name)"
  echo "$(date +%T) $B started (4 to 10 min)"
  for i in $(seq 1 45); do   # 15 min: the build window plus 50 percent
    phase="$(oc get "$B" -n $BNS -o jsonpath='{.status.phase}')"
    case "$phase" in Complete) break;; Failed|Error|Cancelled) oc logs "$B" -n $BNS --tail=30; echo "$B $phase"; exit 1;; esac
    echo "$(date +%T) $B $phase, log lines $(oc logs "$B" -n $BNS 2>/dev/null | wc -l | tr -d ' ') ($i/45)"; sleep 20
  done
  [ "$phase" = Complete ] || { echo "$B still $phase after 15 min: oc logs $B -n $BNS"; exit 1; }
  oc tag "$BNS/keycloak-agent@$(oc get "$B" -n $BNS -o jsonpath='{.status.output.to.imageDigest}')" "$BNS/$TAG" >/dev/null
fi
IMG="$(oc get istag "$TAG" -n $BNS -o jsonpath='{.image.dockerImageReference}')"

if [ "$(jq -r '.spec.image // ""' <<<"$CR")" = "$IMG" ] && [ "$(jq -c '[.spec.features.enabled[]?] | sort' <<<"$CR")" = "$FEATURES" ]; then
  echo "$CR_NAME already runs $IMG"; exit 0
fi
oc patch "$CR_NAME" -n $NS --type merge -p "$(jq -nc --arg i "$IMG" --argjson f "$FEATURES" '{spec:{image:$i, features:{enabled:$f}}}')" >/dev/null
echo "$CR_NAME: spec.image = $IMG, features $FEATURES; Keycloak restarts once (OpenShift login unavailable about a minute)"
GEN="$(oc get "$CR_NAME" -n $NS -o jsonpath='{.metadata.generation}')"
for i in $(seq 1 27); do   # 9 min: the Keycloak rollout window plus 50 percent
  st="$(oc get "$CR_NAME" -n $NS -o json | jq -r --argjson g "$GEN" '[.status.conditions[]? | select(.type == "Ready")][0]
    | if .observedGeneration == $g and .status == "True" then "Ready" else "Ready=\(.status // "-") gen \(.observedGeneration // "-")/\($g)" end')"
  pods="$(oc get pods -n $NS -l "app=keycloak,app.kubernetes.io/instance=${CR_NAME##*/}" \
    -o jsonpath='{range .items[*]}{.metadata.name}={.status.phase}/{.spec.containers[0].image} {end}' | sed "s#$IMG#new#g")"
  [ "$st" = Ready ] && [ -n "$pods" ] && ! grep -q -v -E '=Running/new$' <<<"$(tr ' ' '\n' <<<"$pods" | grep .)" && \
    { echo "$(date +%T) Keycloak Ready on the new image: $pods"; exit 0; }
  echo "$(date +%T) Keycloak $st, pods: $pods ($i/27)"; sleep 20
done
echo "Keycloak not Ready 9 min after the image change: oc get pods,events -n $NS; oc describe $CR_NAME -n $NS"; exit 1
