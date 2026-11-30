#!/usr/bin/env bash
# One-shot, repeatable bootstrap of the "AI Agents in Production" demo on a fresh
# OpenShift 4.22 cluster (with or without OpenShift AI, GitOps or Keycloak already installed: every
# prerequisite is detected and installed only if missing). Idempotent: run it again after a failure or a WARN.
# Expected total: 75-120 min on a bare cluster (operators 10-15, OpenShift AI components 15-40,
# image builds 10, Trusted Artifact Signer 10-15, golden-set eval 10-20, first release run 20-30).
# No manual step: the first release (the production prompt) is promoted by the pipeline onto the Argo CD Application env-secured
# (the Git repo is read-only for releases) and bootstrap waits for it.
#
# Settings: copy install.env.example to install.env and fill it in (INSTALL_ENV=<file> reads another file); bootstrap
# reads it first. The same names can also be exported instead.
# Each model may come from a DIFFERENT OpenAI-compatible endpoint (base URL ending in /v1) with its own key.
# Required:
#   AGENT_ENDPOINT, AGENT_KEY   the agent model both portals run (AGENT_MODEL)
#   GUARD_ENDPOINT, GUARD_KEY   the guard-tier detector + playground external model (GUARD_MODEL)
#   JUDGE_ENDPOINT, JUDGE_KEY   the evaluation judge (JUDGE_MODEL)
#   ASSISTANT_ENDPOINT, ASSISTANT_KEY   the personal assistant's model (ASSISTANT_MODEL); may repeat another role's
# Optional:
#   AGENT_MODEL     upstream model id of the agent (default qwen3-14b)
#   GUARD_MODEL     upstream model id of the guard detector, must return logprobs (default granite-guardian-3-1-8b)
#   JUDGE_MODEL     upstream model id of the evaluation judge (default gpt-oss-120b)
#   ASSISTANT_MODEL upstream model id of the personal assistant; must stream tool calls (default gpt-oss-120b)
#   REPO_URL        Git URL Argo CD syncs from (default: this repo's origin)
#   REPO_REVISION   branch/tag (default: main)
#   RHOAI_CHANNEL / RHOAI_CSV   OpenShift AI channel / pinned CSV (default stable-3.x / rhods-operator.3.5.2)
#   SKIP_BUILDS=1   do not start image builds;  SKIP_SEED=1  skip the demo data (scripts/seed-demo.sh)
set -euo pipefail
cd "$(dirname "$0")"
ENVF="${INSTALL_ENV:-install.env}"
if [ -f "$ENVF" ]; then
  set -a; . "./${ENVF#./}"; set +a
  echo "settings read from $ENVF"
fi

missing=""
for v in AGENT_ENDPOINT AGENT_KEY GUARD_ENDPOINT GUARD_KEY JUDGE_ENDPOINT JUDGE_KEY ASSISTANT_ENDPOINT ASSISTANT_KEY; do
  case "${!v:-}" in ""|*"<"*">"*) missing="$missing $v";; esac   # unset, or still the example placeholder
done
[ -z "$missing" ] || { echo "bootstrap.sh: missing required settings:$missing (copy install.env.example to install.env and fill it in)" >&2; exit 1; }
for t in oc kustomize envsubst openssl python3 curl jq; do command -v $t >/dev/null || { echo "bootstrap.sh: $t is required" >&2; exit 1; }; done
python3 -c 'import yaml' 2>/dev/null || { echo "bootstrap.sh: python3 needs PyYAML" >&2; exit 1; }
export AGENT_MODEL="${AGENT_MODEL:-qwen3-14b}"
export GUARD_MODEL="${GUARD_MODEL:-granite-guardian-3-1-8b}" JUDGE_MODEL="${JUDGE_MODEL:-gpt-oss-120b}"
export ASSISTANT_MODEL="${ASSISTANT_MODEL:-gpt-oss-120b}"
# Kubernetes object names derived from a model id (DNS-1123: lower case, [a-z0-9-], max 63); the defaults map to themselves
dns_name() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g' | cut -c1-63 | sed -E 's/^-+|-+$//g'; }
export AGENT_MODEL_NAME="$(dns_name "$AGENT_MODEL")" GUARD_MODEL_NAME="$(dns_name "$GUARD_MODEL")" JUDGE_MODEL_NAME="$(dns_name "$JUDGE_MODEL")"
# The assistant gets its own MaaS object: the id clients send is the object name, and it must not equal the judge's
# when both roles use the same model (both default to gpt-oss-120b).
export ASSISTANT_MODEL_NAME="$(dns_name "assistant-$ASSISTANT_MODEL")"
export REPO_URL="${REPO_URL:-$(git remote get-url origin 2>/dev/null || echo https://github.com/CHANGEME/parasol-agent-prod.git)}"
export REPO_REVISION="${REPO_REVISION:-main}"
export CLUSTER_DOMAIN="$(oc get dns cluster -o jsonpath='{.spec.baseDomain}')"
host() { echo "$1" | sed -E 's#https?://([^/:]+).*#\1#'; }
port() { local p; p="$(echo "$1" | sed -nE 's#https?://[^/:]+:([0-9]+).*#\1#p')"; echo "${p:-443}"; }
export AGENT_HOST="$(host "$AGENT_ENDPOINT")" AGENT_PORT="$(port "$AGENT_ENDPOINT")" GUARD_HOST="$(host "$GUARD_ENDPOINT")" JUDGE_HOST="$(host "$JUDGE_ENDPOINT")" ASSISTANT_HOST="$(host "$ASSISTANT_ENDPOINT")"

log(){ printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
WARNS=""
warn(){ printf '\033[1;33mWARN: %s\033[0m\n  re-run: %s\n' "$1" "$2"; WARNS="$WARNS\n  - $1: $2"; }
APPS_ENV='$CLUSTER_DOMAIN $REPO_URL $REPO_REVISION $AGENT_ENDPOINT $AGENT_MODEL $AGENT_MODEL_NAME $AGENT_HOST $AGENT_PORT $JUDGE_MODEL $JUDGE_MODEL_NAME $JUDGE_HOST $KEYCLOAK_INTERNAL_URL'

log "Cluster $CLUSTER_DOMAIN, repo $REPO_URL@$REPO_REVISION, agent $AGENT_MODEL@$AGENT_HOST, guard $GUARD_MODEL@$GUARD_HOST, judge $JUDGE_MODEL, assistant $ASSISTANT_MODEL@$ASSISTANT_HOST"

log "1/11 OpenShift GitOps"
if oc get deploy openshift-gitops-server -n openshift-gitops >/dev/null 2>&1; then
  echo "already installed: OpenShift GitOps"
else
  echo "installing: OpenShift GitOps"
  oc apply -f - <<'YAML'
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata: {name: openshift-gitops-operator, namespace: openshift-operators}
spec: {channel: latest, installPlanApproval: Automatic, name: openshift-gitops-operator, source: redhat-operators, sourceNamespace: openshift-marketplace}
YAML
  for i in $(seq 1 45); do oc get deploy openshift-gitops-server -n openshift-gitops >/dev/null 2>&1 && break; echo "$(date +%T) waiting for GitOps operator ($i/45)"; sleep 20; done
fi
oc rollout status deploy/openshift-gitops-server -n openshift-gitops --timeout=600s
oc adm policy add-cluster-role-to-user cluster-admin -z openshift-gitops-argocd-application-controller -n openshift-gitops >/dev/null
# The operator default (2Gi) is too small for this demo on a cluster with OpenShift AI: the controller stalls at the
# limit and every app shows Unknown/Missing. Raise it to 4Gi; the pod is deleted because a StatefulSet does not
# replace a pod that is not Ready.
lim=$(oc get argocd openshift-gitops -n openshift-gitops -o jsonpath='{.spec.controller.resources.limits.memory}')
small=""
case "$lim" in *Gi) [ "${lim%Gi}" -lt 4 ] 2>/dev/null && small=y;; *Mi) [ "${lim%Mi}" -lt 4096 ] 2>/dev/null && small=y;; "") small=y;; esac
if [ -n "$small" ]; then
  echo "Argo CD application controller memory limit ${lim:-unset} -> 4Gi"
  oc patch argocd openshift-gitops -n openshift-gitops --type merge \
    -p '{"spec":{"controller":{"resources":{"limits":{"cpu":"2","memory":"4Gi"},"requests":{"cpu":"500m","memory":"2Gi"}}}}}'
  for i in $(seq 1 20); do
    [ "$(oc get sts openshift-gitops-application-controller -n openshift-gitops -o jsonpath='{.spec.template.spec.containers[0].resources.limits.memory}')" = 4Gi ] && break; sleep 5
  done
  oc delete pod openshift-gitops-application-controller-0 -n openshift-gitops --ignore-not-found
  oc rollout status sts/openshift-gitops-application-controller -n openshift-gitops --timeout=300s
fi

log "2/11 Operators (each: already installed, or installing) and wait for all CSVs"
kustomize build gitops/bootstrap/operators | scripts/ensure-operators.py \
  || { echo "An operator did not reach Succeeded (see FAILED above). Fix or wait, then re-run ./bootstrap.sh"; exit 1; }

log "3/11 Secrets that never go to Git"
for ns in parasol-free parasol-secured parasol-build parasol-eval models-as-a-service redhat-ai-gateway-infra parasol-assistant-free; do
  oc get ns $ns >/dev/null 2>&1 || oc create ns $ns >/dev/null
done
scripts/gen-trusted-keys.sh
for ns in parasol-free parasol-secured; do   # parasol-secured's is replaced by a MaaS key in step 8
  oc -n $ns create secret generic maas-credentials --from-literal=GENAI_API_KEY="$AGENT_KEY" --dry-run=client -o yaml | oc apply -f - >/dev/null
done
# Showcase 4, unsecured assistant: the real upstream model key, read into its configuration (gitops/envs/assistant-free)
oc -n parasol-assistant-free create secret generic assistant-model --from-literal=ASSISTANT_ENDPOINT="$ASSISTANT_ENDPOINT" \
  --from-literal=ASSISTANT_KEY="$ASSISTANT_KEY" --from-literal=ASSISTANT_MODEL="$ASSISTANT_MODEL" --dry-run=client -o yaml | oc apply -f - >/dev/null
oc -n parasol-secured delete secret agent-service-identity --ignore-not-found >/dev/null   # retired dev/dev service identity
scripts/knowledge-base-db.sh   # knowledge-base database credentials per environment (generated once, never printed)
scripts/mail-users.sh   # webmail logins of the demo users on the lab mail server (password = user name)
# OpenShell supervisors re-originate TLS: they trust the cluster's service CA (in-cluster MaaS) through this ConfigMap
# (key ca.crt, gitops/platform/openshell/values.yaml); the gateway pod waits for it.
oc get ns openshell >/dev/null 2>&1 || oc create ns openshell >/dev/null
for i in $(seq 1 30); do   # the service CA ConfigMap appears in a new namespace within seconds
  svc_ca=$(oc get cm openshift-service-ca.crt -n openshell -o jsonpath='{.data.service-ca\.crt}' 2>/dev/null || true); [ -n "$svc_ca" ] && break; sleep 2; done
oc -n openshell create configmap openshell-destination-ca --from-literal=ca.crt="$svc_ca" --dry-run=client -o yaml | oc apply -f - >/dev/null
scripts/maas-ext-model-secrets.sh   # upstream keys: agent model <- AGENT_KEY, guard model <- GUARD_KEY, judge <- JUDGE_KEY, assistant <- ASSISTANT_KEY
ns=redhat-ai-gateway-infra   # MaaS API database (gitops/platform/rhoai/maas-db.yaml): password generated once, never printed
if ! oc get secret maas-postgres -n $ns >/dev/null 2>&1; then
  pw=$(openssl rand -hex 16)
  oc -n $ns create secret generic maas-postgres --from-literal=user=maas --from-literal=password="$pw" >/dev/null
  oc -n $ns create secret generic maas-db-config --from-literal=DB_CONNECTION_URL="postgresql://maas:${pw}@maas-postgres.${ns}.svc:5432/maas?sslmode=disable" >/dev/null
  unset pw; echo "MaaS database secrets created"
fi

log "4/11 Keycloak instance"
KC_APP=0
if oc get application platform-keycloak-instance -n openshift-gitops >/dev/null 2>&1; then
  echo "already installed: Keycloak (this demo's instance, Argo platform-keycloak-instance)"; KC_APP=1
elif [ -n "$(oc get keycloaks.k8s.keycloak.org -n keycloak -o name 2>/dev/null)" ]; then
  echo "already installed: Keycloak ($(oc get keycloaks.k8s.keycloak.org -n keycloak -o name | head -1)), realm parasol is imported into it"
  [ -n "$(oc get keycloaks.k8s.keycloak.org keycloak -n keycloak -o name 2>/dev/null)" ] || \
    warn "the lab Keycloak in namespace keycloak is not named 'keycloak' (realm-import keycloakCRName)" "edit gitops/platform/keycloak/realm-import.yaml"
else
  echo "installing: Keycloak (gitops/platform/keycloak-instance) at https://sso.apps.$CLUSTER_DOMAIN"; KC_APP=1
  oc get ns keycloak >/dev/null 2>&1 || oc create ns keycloak >/dev/null
  oc get secret keycloak-db -n keycloak >/dev/null 2>&1 || \
    oc -n keycloak create secret generic keycloak-db --from-literal=username=keycloak --from-literal=password="$(openssl rand -hex 16)" >/dev/null
fi
scripts/java4shell-keycloak.sh || warn "java4shell mitigation not applied to Keycloak" scripts/java4shell-keycloak.sh

# Secured workloads reach Keycloak by its in-cluster Service (their egress has no route to the cluster ingress);
# the tokens keep the public issuer (realm frontendUrl, scripts/agent-clients.sh). The lab's instance serves TLS
# on Service keycloak with a service-serving certificate; this demo's own instance serves plain HTTP in-cluster.
if [ -z "${KEYCLOAK_INTERNAL_URL:-}" ]; then
  if [ $KC_APP = 1 ]; then KEYCLOAK_INTERNAL_URL=http://keycloak-service.keycloak.svc:8080
  elif oc get svc keycloak -n keycloak >/dev/null 2>&1; then KEYCLOAK_INTERNAL_URL=https://keycloak.keycloak.svc:8443
  else KEYCLOAK_INTERNAL_URL=https://keycloak-service.keycloak.svc:8443; fi
fi
export KEYCLOAK_INTERNAL_URL; echo "Keycloak in-cluster: $KEYCLOAK_INTERNAL_URL"

log "5/11 OpenShift AI platform (DSCInitialization, DataScienceCluster, dashboard config)"
scripts/rhoai-enable.sh || warn "OpenShift AI platform objects not complete" scripts/rhoai-enable.sh

log "6/11 Argo CD app-of-apps"
# A promoted release lives on the Application, not in Git (spec.source.kustomize.images/replicas, set by
# the pipeline's promote). Read it first and put it back, so a re-run never rolls the secured portal back.
# Same for env-secured-tools (the onboarding pipeline's promoted third-party digest).
PINS=""   # lines: app|images|replicas
for app in env-secured env-secured-tools; do
  i=$(oc get application $app -n openshift-gitops -o jsonpath='{.spec.source.kustomize.images}' 2>/dev/null || true)
  r=$(oc get application $app -n openshift-gitops -o jsonpath='{.spec.source.kustomize.replicas}' 2>/dev/null || true)
  [ -n "$i" ] && PINS="$PINS$app|$i|${r:-null}"$'\n'
done
kustomize build gitops/bootstrap/apps | envsubst "$APPS_ENV" | oc apply -f -
while IFS='|' read -r app i r; do
  [ -n "$app" ] || continue
  oc patch application "$app" -n openshift-gitops --type merge \
    -p "{\"spec\":{\"source\":{\"kustomize\":{\"images\":$i,\"replicas\":$r}}}}" >/dev/null
  echo "kept the promoted pin on $app: $i"
done <<< "$PINS"
[ $KC_APP = 1 ] && envsubst "$APPS_ENV" < gitops/bootstrap/optional/platform-keycloak-instance.yaml | oc apply -f -

log "7/11 Images (built from this checkout; the secured portal is built by the release pipeline)"
if [ "${SKIP_BUILDS:-0}" = 1 ]; then echo "SKIP_BUILDS=1"
else scripts/build-images.sh || warn "an image build failed" scripts/build-images.sh
  # Keycloak with the agent mapper (personal assistants); an image change restarts Keycloak once
  scripts/keycloak-agent-image.sh || warn "Keycloak agent image not applied: personal assistants get no tool rights" scripts/keycloak-agent-image.sh
fi

log "8/11 Keycloak realm, portal login client, agent identities"
for i in $(seq 1 60); do curl -skf "https://sso.apps.$CLUSTER_DOMAIN/realms/parasol" >/dev/null && break
  echo "$(date +%T) waiting for realm parasol at https://sso.apps.$CLUSTER_DOMAIN ($i/60)"; sleep 15; done
scripts/portal-oidc-client.sh || warn "portal OIDC client Secret missing; both portals cannot start" scripts/portal-oidc-client.sh
scripts/portal-users.sh >/dev/null || warn "contractor group/user not ensured" scripts/portal-users.sh
scripts/knowledge-base-client.sh || warn "knowledge-base client/role missing; search_knowledge is refused at the gateway" scripts/knowledge-base-client.sh
scripts/currency-converter-client.sh || warn "currency-converter client/role missing; convert_currency is refused at the gateway" scripts/currency-converter-client.sh
scripts/mail-client.sh || warn "parasol-mail client/roles missing; the mail tools are refused at the gateway" scripts/mail-client.sh
scripts/agent-clients.sh || warn "agent identities (parasol-claims-agent / parasol-fraud-agent) not ensured; secured tool calls fail" scripts/agent-clients.sh
# before MaaS/Authorino: scripts/authorino-tls.sh checks the gateway with an agent's on-behalf-of token

log "9/11 MaaS: Authorino TLS, tiers, keys"
for i in $(seq 1 40); do oc rollout status deploy/guardrails-proxy -n parasol-secured --timeout=5s >/dev/null 2>&1 && break
  echo "$(date +%T) waiting for guardrails-proxy (Argo platform-guardrails) ($i/40)"; sleep 15; done
scripts/kuadrant-ready.sh || warn "Kuadrant not Ready: no AuthPolicy is enforced (MaaS keys fail with 500)" scripts/kuadrant-ready.sh
scripts/authorino-tls.sh || warn "Authorino TLS not applied (reverted); MaaS stays NotReady" scripts/authorino-tls.sh
for i in $(seq 1 60); do [ "$(oc get datasciencecluster -o jsonpath='{.items[0].status.conditions[?(@.type=="ModelsAsAServiceReady")].status}')" = True ] && break; echo "$(date +%T) waiting for ModelsAsAServiceReady ($i/60)"; sleep 30; done
kustomize build gitops/platform/maas-tiers | envsubst '$GUARD_HOST $GUARD_MODEL $GUARD_MODEL_NAME $AGENT_MODEL_NAME $ASSISTANT_HOST $ASSISTANT_MODEL $ASSISTANT_MODEL_NAME' | oc apply -f - \
  || warn "MaaS tiers not applied (MaaS CRDs not ready?)" "./bootstrap.sh"
scripts/maas-key.sh || warn "no MaaS key minted; parasol-secured keeps the upstream key" scripts/maas-key.sh
scripts/maas-portal-keys.sh || warn "secured portal per-group MaaS keys (STAFF/CONTRACTOR) missing; the secured portal cannot start" scripts/maas-portal-keys.sh
scripts/maas-tier-keys.sh || warn "tier keys missing; NeMo (parasol-nemo-judge) cannot start, claims-db tool calls are blocked" scripts/maas-tier-keys.sh
scripts/maas-model-keys.sh || warn "per-model Secrets not all created" scripts/maas-model-keys.sh
scripts/maas-eval-key.sh || warn "release-eval MaaS key not minted yet (scripts/eval-seed.sh retries it)" scripts/maas-eval-key.sh

log "10/11 Supply chain (SPIRE, Trusted Artifact Signer, cosign key, admission)"
scripts/supply-chain.sh || warn "supply chain incomplete" scripts/supply-chain.sh

log "11/11 Demo data, consoles, status"
if [ "${SKIP_SEED:-0}" = 1 ]; then echo "SKIP_SEED=1"
else scripts/seed-demo.sh || warn "demo data incomplete (the lines above name each step)" scripts/seed-demo.sh; fi
scripts/knowledge-base-ingest.sh || warn "knowledge base not loaded (search_knowledge returns nothing)" scripts/knowledge-base-ingest.sh
scripts/showroom-framing.sh || warn "console framing headers not applied; Showroom console tabs stay blank" scripts/showroom-framing.sh
scripts/console-plugins.sh || warn "console plugins not enabled; the PipelineRun graph and the Connectivity Link views will be missing" scripts/console-plugins.sh
envsubst '$CLUSTER_DOMAIN' < gitops/platform/mcp-catalog/parasol-mcp-catalog.yaml | oc apply -f - >/dev/null \
  || warn "Parasol MCP servers missing from the OpenShift AI catalog" "./bootstrap.sh"
envsubst '$CLUSTER_DOMAIN' < gitops/platform/mcp-catalog/gen-ai-mcp-servers.yaml | oc apply -f - >/dev/null \
  || warn "Parasol MCP gateway missing from Gen AI studio AI asset endpoints" "./bootstrap.sh"
oc apply -f gitops/platform/agent-catalog/parasol-agent-catalog.yaml >/dev/null \
  || warn "Parasol agents missing from the OpenShift AI catalog" "oc apply -f gitops/platform/agent-catalog/parasol-agent-catalog.yaml"
echo "Showcase 8: onboarding the partner bank's exchange-rate service 1.4.2 (scan, tool check, sign, promote; ~3 min)"
scripts/tool-rugpull.sh onboard 1.4.2 --wait || warn "currency-converter 1.4.2 not onboarded; the secured assistant has no exchange-rate tool" "scripts/tool-rugpull.sh onboard 1.4.2 --wait"
echo "first release: the production prompt is promoted onto env-secured, the shortened candidate is blocked by the gate (~20-30 min)"
scripts/pipeline-runs.sh --wait || warn "production release not promoted; the secured portal stays at 0 replicas" "scripts/pipeline-runs.sh --wait"
# Showcase 4: Marcus's personal assistant (OpenShell sandbox, sign-in client, MaaS key in its provider, night job).
# The openshell CLI 0.1.7 signs in without a browser (scripts/openshell-login.sh).
if command -v openshell >/dev/null; then
  oc rollout status statefulset/openshell -n openshell --timeout=600s >/dev/null 2>&1 || true
  scripts/assistant-provision.sh marcus || warn "Marcus's assistant not provisioned" "scripts/assistant-provision.sh marcus"
else warn "openshell CLI 0.1.7 not on PATH: Marcus's assistant not provisioned" "scripts/assistant-provision.sh marcus"; fi
scripts/status.sh || true

[ -n "$WARNS" ] && printf '\n\033[1;33mFinished with warnings (each line: what, then the command to re-run):\033[0m%b\n' "$WARNS"
cat <<MSG

Showroom guide: https://showroom-parasol-showroom.apps.$CLUSTER_DOMAIN
MSG
