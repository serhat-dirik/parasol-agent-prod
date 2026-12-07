#!/usr/bin/env bash
# install-step.sh <step> : one step of the install, run by an Argo CD hook Job of the root Application parasol
# (gitops/bootstrap, started by install.sh) from a clone of this repository, in the installer image.
# Environment: the values ConfigMap install-values (non-secret settings computed by install.sh) and the Secret
# install-secrets (AGENT_KEY, GUARD_KEY, JUDGE_KEY, ASSISTANT_KEY). A WARN is printed with its re-run command and the
# step continues (install.sh lists them at the end); only a failed precondition exits 1.
# Steps, in order: operators secrets keycloak rhoai | images identities maas supply-chain demo release assistant status
set -uo pipefail
cd "$(dirname "$0")/.."
STEP="${1:?usage: $0 <step>}"
log(){ printf '\n==> %s\n' "$*"; }
warn(){ printf 'WARN: %s\n  re-run: %s\n' "$1" "$2"; }

case "$STEP" in
operators)
  log "Operators (each: already installed, or installing) and wait for all CSVs"
  kustomize build gitops/bootstrap/operators | scripts/ensure-operators.py \
    || { echo "An operator did not reach Succeeded (see FAILED above). Fix or wait, then re-run: ./install.sh --step operators"; exit 1; }
  ;;
secrets)
  log "Secrets that never go to Git"
  for ns in parasol-free parasol-secured parasol-build parasol-eval models-as-a-service redhat-ai-gateway-infra parasol-assistant-free; do
    oc get ns $ns >/dev/null 2>&1 || oc create ns $ns >/dev/null
  done
  scripts/gen-trusted-keys.sh
  for ns in parasol-free parasol-secured; do   # parasol-secured's is replaced by a MaaS key in step maas
    oc -n $ns create secret generic maas-credentials --from-literal=GENAI_API_KEY="$AGENT_KEY" --dry-run=client -o yaml | oc apply -f - >/dev/null
  done
  oc -n parasol-secured delete secret agent-service-identity --ignore-not-found >/dev/null   # retired dev/dev service identity
  scripts/knowledge-base-db.sh   # knowledge-base database credentials per environment (generated once, never printed)
  scripts/mail-users.sh   # webmail logins of the demo users on the lab mail server (password = user name)
  # OpenShell supervisors re-originate TLS: they trust the cluster's service CA (in-cluster MaaS) through this ConfigMap
  # (key ca.crt, gitops/platform/openshell/values.yaml); the gateway pod waits for it.
  oc get ns openshell >/dev/null 2>&1 || oc create ns openshell >/dev/null
  svc_ca=""
  for i in $(seq 1 30); do   # the service CA ConfigMap appears in a new namespace within seconds
    svc_ca=$(oc get cm openshift-service-ca.crt -n openshell -o jsonpath='{.data.service-ca\.crt}' 2>/dev/null || true); [ -n "$svc_ca" ] && break; sleep 2; done
  oc -n openshell create configmap openshell-destination-ca --from-literal=ca.crt="$svc_ca" --dry-run=client -o yaml | oc apply -f - >/dev/null
  scripts/maas-ext-model-secrets.sh   # upstream keys: agent model <- AGENT_KEY, guard <- GUARD_KEY, judge <- JUDGE_KEY, assistant <- ASSISTANT_KEY
  ns=redhat-ai-gateway-infra   # MaaS API database (gitops/platform/rhoai/maas-db.yaml): password generated once, never printed
  if ! oc get secret maas-postgres -n $ns >/dev/null 2>&1; then
    pw=$(openssl rand -hex 16)
    oc -n $ns create secret generic maas-postgres --from-literal=user=maas --from-literal=password="$pw" >/dev/null
    oc -n $ns create secret generic maas-db-config --from-literal=DB_CONNECTION_URL="postgresql://maas:${pw}@maas-postgres.${ns}.svc:5432/maas?sslmode=disable" >/dev/null
    unset pw; echo "MaaS database secrets created"
  fi
  ;;
keycloak)
  log "Keycloak instance"
  if [ "$KC_APP" = 1 ]; then   # this demo's own instance (Application platform-keycloak-instance, rendered by the chart)
    echo "Keycloak: this demo's instance (gitops/platform/keycloak-instance) at https://sso.apps.$CLUSTER_DOMAIN"
    oc get ns keycloak >/dev/null 2>&1 || oc create ns keycloak >/dev/null
    oc get secret keycloak-db -n keycloak >/dev/null 2>&1 || \
      oc -n keycloak create secret generic keycloak-db --from-literal=username=keycloak --from-literal=password="$(openssl rand -hex 16)" >/dev/null
  else
    echo "already installed: Keycloak ($(oc get keycloaks.k8s.keycloak.org -n keycloak -o name | head -1)), realm parasol is imported into it"
    [ -n "$(oc get keycloaks.k8s.keycloak.org keycloak -n keycloak -o name 2>/dev/null)" ] || \
      warn "the lab Keycloak in namespace keycloak is not named 'keycloak' (realm-import keycloakCRName)" "edit gitops/platform/keycloak/realm-import.yaml"
  fi
  scripts/java4shell-keycloak.sh || warn "java4shell mitigation not applied to Keycloak" "./install.sh --step keycloak"
  ;;
rhoai)
  log "OpenShift AI platform (DSCInitialization, DataScienceCluster, dashboard config)"
  scripts/rhoai-enable.sh || warn "OpenShift AI platform objects not complete" "./install.sh --step rhoai"
  ;;
images)
  log "Images (built from this revision; the secured portal is built by the release pipeline)"
  if [ "${SKIP_BUILDS:-0}" = 1 ]; then echo "SKIP_BUILDS=1"
  else scripts/build-images.sh || warn "an image build failed" "./install.sh --step images"
    # Keycloak with the agent mapper (personal assistants); an image change restarts Keycloak once
    scripts/keycloak-agent-image.sh || warn "Keycloak agent image not applied: personal assistants get no tool rights" "./install.sh --step images"
  fi
  ;;
identities)
  log "Keycloak realm, portal login client, agent identities"
  for i in $(seq 1 60); do curl -skf "https://sso.apps.$CLUSTER_DOMAIN/realms/parasol" >/dev/null && break
    echo "$(date +%T) waiting for realm parasol at https://sso.apps.$CLUSTER_DOMAIN ($i/60)"; sleep 15; done
  scripts/portal-oidc-client.sh || warn "portal OIDC client Secret missing; both portals cannot start" "./install.sh --step identities"
  scripts/portal-users.sh >/dev/null || warn "contractor group/user not ensured" "./install.sh --step identities"
  scripts/knowledge-base-client.sh || warn "knowledge-base client/role missing; search_knowledge is refused at the gateway" "./install.sh --step identities"
  scripts/currency-converter-client.sh || warn "currency-converter client/role missing; convert_currency is refused at the gateway" "./install.sh --step identities"
  scripts/mail-client.sh || warn "parasol-mail client/roles missing; the mail tools are refused at the gateway" "./install.sh --step identities"
  scripts/agent-clients.sh || warn "agent identities (parasol-claims-agent / parasol-fraud-agent) not ensured; secured tool calls fail" "./install.sh --step identities"
  ;;
maas)
  log "MaaS: Authorino TLS, tiers, keys"
  for i in $(seq 1 40); do oc rollout status deploy/guardrails-proxy -n parasol-secured --timeout=5s >/dev/null 2>&1 && break
    echo "$(date +%T) waiting for guardrails-proxy (Argo platform-guardrails) ($i/40)"; sleep 15; done
  scripts/kuadrant-ready.sh || warn "Kuadrant not Ready: no AuthPolicy is enforced (MaaS keys fail with 500)" "./install.sh --step maas"
  scripts/authorino-tls.sh || warn "Authorino TLS not applied (reverted); MaaS stays NotReady" "./install.sh --step maas"
  for i in $(seq 1 60); do [ "$(oc get datasciencecluster -o jsonpath='{.items[0].status.conditions[?(@.type=="ModelsAsAServiceReady")].status}')" = True ] && break; echo "$(date +%T) waiting for ModelsAsAServiceReady ($i/60)"; sleep 30; done
  kustomize build gitops/platform/maas-tiers | envsubst '$GUARD_HOST $GUARD_MODEL $GUARD_MODEL_NAME $AGENT_MODEL_NAME $ASSISTANT_HOST $ASSISTANT_MODEL $ASSISTANT_MODEL_NAME' | oc apply -f - \
    || warn "MaaS tiers not applied (MaaS CRDs not ready?)" "./install.sh --step maas"
  scripts/maas-key.sh || warn "no MaaS key minted; parasol-secured keeps the upstream key" "./install.sh --step maas"
  scripts/maas-portal-keys.sh || warn "secured portal per-group MaaS keys (STAFF/CONTRACTOR) missing; the secured portal cannot start" "./install.sh --step maas"
  scripts/maas-tier-keys.sh || warn "tier keys missing; NeMo (parasol-nemo-judge) cannot start, claims-db tool calls are blocked" "./install.sh --step maas"
  # Showcase 4, unsecured assistant: its own MaaS key (5M tokens a day, 7 days), read into its configuration
  scripts/assistant-free-key.sh || warn "unsecured assistant has no model key; it does not start" "./install.sh --step maas"
  scripts/maas-model-keys.sh || warn "per-model Secrets not all created" "./install.sh --step maas"
  scripts/maas-eval-key.sh || warn "release-eval MaaS key not minted yet (scripts/eval-seed.sh retries it)" "./install.sh --step maas"
  ;;
supply-chain)
  log "Supply chain (SPIRE, Trusted Artifact Signer, cosign key, admission)"
  scripts/supply-chain.sh || warn "supply chain incomplete" "./install.sh --step supply-chain"
  ;;
demo)
  log "Demo data, consoles, catalogs, onboarded exchange-rate service"
  if [ "${SKIP_SEED:-0}" = 1 ]; then echo "SKIP_SEED=1"
  else scripts/seed-demo.sh || warn "demo data incomplete (the lines above name each step)" "./install.sh --step demo"; fi
  scripts/knowledge-base-ingest.sh || warn "knowledge base not loaded (search_knowledge returns nothing)" "./install.sh --step demo"
  scripts/showroom-framing.sh || warn "console framing headers not applied; Showroom console tabs stay blank" "./install.sh --step demo"
  scripts/console-plugins.sh || warn "console plugins not enabled; the PipelineRun graph and the Connectivity Link views will be missing" "./install.sh --step demo"
  envsubst '$CLUSTER_DOMAIN' < gitops/platform/mcp-catalog/parasol-mcp-catalog.yaml | oc apply -f - >/dev/null \
    || warn "Parasol MCP servers missing from the OpenShift AI catalog" "./install.sh --step demo"
  envsubst '$CLUSTER_DOMAIN' < gitops/platform/mcp-catalog/gen-ai-mcp-servers.yaml | oc apply -f - >/dev/null \
    || warn "Parasol MCP gateway missing from Gen AI studio AI asset endpoints" "./install.sh --step demo"
  oc apply -f gitops/platform/agent-catalog/parasol-agent-catalog.yaml >/dev/null \
    || warn "Parasol agents missing from the OpenShift AI catalog" "./install.sh --step demo"
  echo "Showcase 8: onboarding the partner bank's exchange-rate service 1.4.2 (scan, tool check, sign, promote; ~3 min)"
  scripts/tool-rugpull.sh onboard 1.4.2 --wait || warn "currency-converter 1.4.2 not onboarded; the secured assistant has no exchange-rate tool" "./install.sh --step demo"
  ;;
release)
  log "First release: the production prompt is promoted onto env-secured, the shortened candidate is blocked by the gate (~20-30 min)"
  scripts/pipeline-runs.sh --wait || warn "production release not promoted; the secured portal stays at 0 replicas" "./install.sh --step release"
  ;;
assistant)
  log "Showcase 4: Marcus's personal assistant (OpenShell sandbox, sign-in client, MaaS key in its provider, night job)"
  # Argo CD keeps the cluster's API list it read before the Agent Sandbox CRDs existed, so the OpenShell chart's preflight
  # fails (sync Unknown) until the application controller restarts.
  if [ "$(oc get application platform-openshell-gateway -n openshift-gitops -o jsonpath='{.status.sync.status}')" = Unknown ]; then
    echo "platform-openshell-gateway does not render (Argo CD's API list predates the Agent Sandbox CRDs): restarting the application controller"
    oc delete pod openshift-gitops-application-controller-0 -n openshift-gitops >/dev/null
    oc rollout status sts/openshift-gitops-application-controller -n openshift-gitops --timeout=300s >/dev/null; sleep 30
    oc annotate application platform-openshell-gateway -n openshift-gitops argocd.argoproj.io/refresh=hard --overwrite >/dev/null
  fi
  for i in $(seq 1 60); do oc get statefulset openshell -n openshell >/dev/null 2>&1 && break
    echo "$(date +%T) waiting for the OpenShell gateway (Argo platform-openshell-gateway) ($i/60)"; sleep 10; done
  oc rollout status statefulset/openshell -n openshell --timeout=600s >/dev/null 2>&1 || true
  scripts/assistant-provision.sh marcus || warn "Marcus's assistant not provisioned" "./install.sh --step assistant"
  ;;
status)
  scripts/status.sh || true
  echo; echo "Showroom guide: https://showroom-parasol-showroom.apps.$CLUSTER_DOMAIN"
  ;;
*) echo "unknown step: $STEP" >&2; exit 2;;
esac
exit 0
