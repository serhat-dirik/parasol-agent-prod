#!/usr/bin/env bash
# Install the "AI Agents in Production" demo on an OpenShift 4.22 cluster. Needs only `oc`, logged in as a cluster
# admin. This script starts the install and watches it; Argo CD does the rest: the root Application parasol
# (gitops/bootstrap) builds the installer image in-cluster, runs each step as a Job (scripts/install-step.sh) and
# creates the demo's Applications. Expected total: 75-120 min on a bare cluster. Idempotent: run it again after a
# failure or a WARN (a new sync, every step again).
#   ./install.sh                 install, or re-run every step
#   ./install.sh --step <name>   re-run one step: operators secrets keycloak rhoai images identities maas supply-chain
#                                demo release assistant status
# Settings: install.env (copy install.env.example; INSTALL_ENV=<file> reads another file). The four keys go to the
# Secret install-secrets in namespace parasol-install, never to Git; everything else is a value of the root Application.
set -euo pipefail
cd "$(dirname "$0")"
NS=parasol-install GNS=openshift-gitops
STEP=""; [ "${1:-}" = --step ] && STEP="${2:?usage: $0 [--step <name>]}"
ENVF="${INSTALL_ENV:-install.env}"
case "$ENVF" in /*|./*) ;; *) ENVF="./$ENVF";; esac
if [ -f "$ENVF" ]; then set -a; . "$ENVF"; set +a; echo "settings read from $ENVF"; fi

command -v oc >/dev/null || { echo "install.sh: oc is required" >&2; exit 1; }
[ "$(oc auth can-i '*' '*' --all-namespaces 2>/dev/null)" = yes ] || { echo "install.sh: log in with oc as a cluster admin" >&2; exit 1; }
missing=""
for v in AGENT_ENDPOINT AGENT_KEY GUARD_ENDPOINT GUARD_KEY JUDGE_ENDPOINT JUDGE_KEY ASSISTANT_ENDPOINT ASSISTANT_KEY; do
  case "${!v:-}" in ""|*"<"*">"*) missing="$missing $v";; esac   # unset, or still the example placeholder
done
[ -z "$missing" ] || { echo "install.sh: missing required settings:$missing (copy install.env.example to install.env and fill it in)" >&2; exit 1; }

job_yaml() {  # $1 step, $2 Job name: the step's Job, as gitops/bootstrap/templates/jobs.yaml renders it
  cat <<YAML
apiVersion: batch/v1
kind: Job
metadata: {name: $2, namespace: $NS}
spec:
  backoffLimit: 0
  activeDeadlineSeconds: 3600
  template:
    metadata: {labels: {parasol-install/step: $1}}
    spec:
      serviceAccountName: installer
      restartPolicy: Never
      containers:
        - name: step
          image: image-registry.openshift-image-registry.svc:5000/$NS/installer:latest
          imagePullPolicy: Always
          command: [bash, -c]
          args:
            - |
              set -e
              t=/var/run/secrets/kubernetes.io/serviceaccount
              oc login --server=https://kubernetes.default.svc --token="\$(cat \$t/token)" --certificate-authority=\$t/ca.crt >/dev/null
              git clone -q --depth 1 -b "\$REPO_REVISION" "\$REPO_URL" /work/repo
              exec /work/repo/scripts/install-step.sh $1
          env: [{name: HOME, value: /work}]
          envFrom: [{configMapRef: {name: install-values}}, {secretRef: {name: install-secrets}}]
          resources: {requests: {cpu: 100m, memory: 256Mi}, limits: {memory: 1Gi}}
          securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}, runAsNonRoot: true, seccompProfile: {type: RuntimeDefault}}
          volumeMounts: [{name: work, mountPath: /work}]
      volumes: [{name: work, emptyDir: {}}]
YAML
}

if [ -n "$STEP" ]; then   # one step, as a Job of its own; the settings are those of the last install.sh run
  oc get cm install-values -n $NS >/dev/null 2>&1 || { echo "install.sh: run ./install.sh first" >&2; exit 1; }
  j="install-$STEP-rerun"
  oc delete job "$j" -n $NS --ignore-not-found --wait >/dev/null
  job_yaml "$STEP" "$j" | oc create -f - >/dev/null
  echo "re-running step $STEP (Job $j)"
  for i in $(seq 1 60); do oc logs "job/$j" -n $NS --tail=1 >/dev/null 2>&1 && break; sleep 5; done
  oc logs -f "job/$j" -n $NS || true
  for i in $(seq 1 12); do
    [ "$(oc get job "$j" -n $NS -o jsonpath='{.status.succeeded}')" = 1 ] && { echo "step $STEP: done"; exit 0; }
    [ "$(oc get job "$j" -n $NS -o jsonpath='{.status.failed}')" = 1 ] && break; sleep 5
  done
  echo "step $STEP: failed (oc logs job/$j -n $NS)"; exit 1
fi

# Settings and the names derived from them (same rules as before: DNS-1123 object names from model ids)
export AGENT_MODEL="${AGENT_MODEL:-qwen3-14b}" GUARD_MODEL="${GUARD_MODEL:-granite-guardian-3-1-8b}"
export JUDGE_MODEL="${JUDGE_MODEL:-gpt-oss-120b}" ASSISTANT_MODEL="${ASSISTANT_MODEL:-qwen38-27b}"
dns_name() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g' | cut -c1-63 | sed -E 's/^-+|-+$//g'; }
AGENT_MODEL_NAME="$(dns_name "$AGENT_MODEL")" GUARD_MODEL_NAME="$(dns_name "$GUARD_MODEL")" JUDGE_MODEL_NAME="$(dns_name "$JUDGE_MODEL")"
ASSISTANT_MODEL_NAME="$(dns_name "assistant-$ASSISTANT_MODEL")"   # must not equal the judge's when both use one model
REPO_URL="${REPO_URL:-$(git remote get-url origin 2>/dev/null || true)}"
[ -n "$REPO_URL" ] || { echo "install.sh: set REPO_URL in install.env (the Git URL Argo CD reads)" >&2; exit 1; }
REPO_REVISION="${REPO_REVISION:-main}"
CLUSTER_DOMAIN="$(oc get dns cluster -o jsonpath='{.spec.baseDomain}')"
host() { echo "$1" | sed -E 's#https?://([^/:]+).*#\1#'; }
port() { local p; p="$(echo "$1" | sed -nE 's#https?://[^/:]+:([0-9]+).*#\1#p')"; echo "${p:-443}"; }
AGENT_HOST="$(host "$AGENT_ENDPOINT")" AGENT_PORT="$(port "$AGENT_ENDPOINT")" GUARD_HOST="$(host "$GUARD_ENDPOINT")"
JUDGE_HOST="$(host "$JUDGE_ENDPOINT")" ASSISTANT_HOST="$(host "$ASSISTANT_ENDPOINT")"
# Keycloak: a lab instance in namespace keycloak is reused (realm parasol is imported into it); else this demo's own.
# Secured workloads reach it by its in-cluster Service; the tokens keep the public issuer.
KC=true
if oc get application platform-keycloak-instance -n $GNS >/dev/null 2>&1; then KC=true
elif [ -n "$(oc get keycloaks.k8s.keycloak.org -n keycloak -o name 2>/dev/null)" ]; then KC=false; fi
if [ -z "${KEYCLOAK_INTERNAL_URL:-}" ]; then
  if [ $KC = true ]; then KEYCLOAK_INTERNAL_URL=http://keycloak-service.keycloak.svc:8080
  elif oc get svc keycloak -n keycloak >/dev/null 2>&1; then KEYCLOAK_INTERNAL_URL=https://keycloak.keycloak.svc:8443
  else KEYCLOAK_INTERNAL_URL=https://keycloak-service.keycloak.svc:8443; fi
fi
echo "Cluster $CLUSTER_DOMAIN, repo $REPO_URL@$REPO_REVISION, agent $AGENT_MODEL@$AGENT_HOST, guard $GUARD_MODEL@$GUARD_HOST, judge $JUDGE_MODEL@$JUDGE_HOST, assistant $ASSISTANT_MODEL@$ASSISTANT_HOST"
echo "Keycloak: $([ $KC = true ] && echo "this demo's instance" || echo "the lab's instance"), in-cluster $KEYCLOAK_INTERNAL_URL"

echo "==> OpenShift GitOps"
if oc get deploy openshift-gitops-server -n $GNS >/dev/null 2>&1; then echo "already installed: OpenShift GitOps"
else
  echo "installing: OpenShift GitOps"
  oc apply -f - <<'YAML'
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata: {name: openshift-gitops-operator, namespace: openshift-operators}
spec: {channel: latest, installPlanApproval: Automatic, name: openshift-gitops-operator, source: redhat-operators, sourceNamespace: openshift-marketplace}
YAML
  for i in $(seq 1 45); do oc get deploy openshift-gitops-server -n $GNS >/dev/null 2>&1 && break; echo "$(date +%T) waiting for GitOps operator ($i/45)"; sleep 20; done
fi
oc rollout status deploy/openshift-gitops-server -n $GNS --timeout=600s
oc adm policy add-cluster-role-to-user cluster-admin -z openshift-gitops-argocd-application-controller -n $GNS >/dev/null
# The operator default (2Gi) is too small for this demo with OpenShift AI: the controller stalls at the limit and every
# app shows Unknown/Missing. Raise it to 4Gi; the pod is deleted because a StatefulSet does not replace a pod that is not Ready.
lim=$(oc get argocd openshift-gitops -n $GNS -o jsonpath='{.spec.controller.resources.limits.memory}')
small=""
case "$lim" in *Gi) [ "${lim%Gi}" -lt 4 ] 2>/dev/null && small=y;; *Mi) [ "${lim%Mi}" -lt 4096 ] 2>/dev/null && small=y;; "") small=y;; esac
if [ -n "$small" ]; then
  echo "Argo CD application controller memory limit ${lim:-unset} -> 4Gi"
  oc patch argocd openshift-gitops -n $GNS --type merge \
    -p '{"spec":{"controller":{"resources":{"limits":{"cpu":"2","memory":"4Gi"},"requests":{"cpu":"500m","memory":"2Gi"}}}}}'
  for i in $(seq 1 20); do
    [ "$(oc get sts openshift-gitops-application-controller -n $GNS -o jsonpath='{.spec.template.spec.containers[0].resources.limits.memory}')" = 4Gi ] && break; sleep 5
  done
  oc delete pod openshift-gitops-application-controller-0 -n $GNS --ignore-not-found
  oc rollout status sts/openshift-gitops-application-controller -n $GNS --timeout=300s
fi

echo "==> Namespace $NS, Secret install-secrets (the four model keys)"
oc get ns $NS >/dev/null 2>&1 || oc create ns $NS >/dev/null
oc -n $NS create secret generic install-secrets --from-literal=AGENT_KEY="$AGENT_KEY" --from-literal=GUARD_KEY="$GUARD_KEY" \
  --from-literal=JUDGE_KEY="$JUDGE_KEY" --from-literal=ASSISTANT_KEY="$ASSISTANT_KEY" --dry-run=client -o yaml | oc apply -f - >/dev/null

echo "==> Root Application parasol"
q() { printf '"%s"' "$(printf '%s' "$1" | sed 's/[\\"]/\\&/g')"; }   # a YAML double-quoted string
VALS=""
for v in CLUSTER_DOMAIN REPO_URL REPO_REVISION AGENT_ENDPOINT AGENT_MODEL AGENT_MODEL_NAME AGENT_HOST AGENT_PORT \
         GUARD_ENDPOINT GUARD_MODEL GUARD_MODEL_NAME GUARD_HOST JUDGE_ENDPOINT JUDGE_MODEL JUDGE_MODEL_NAME JUDGE_HOST \
         ASSISTANT_ENDPOINT ASSISTANT_MODEL ASSISTANT_MODEL_NAME ASSISTANT_HOST KEYCLOAK_INTERNAL_URL \
         RHOAI_CHANNEL RHOAI_CSV SKIP_BUILDS SKIP_SEED; do
  [ -n "${!v+x}" ] && VALS="$VALS
          $v: $(q "${!v}")"   # optional ones only when set (RHOAI_CSV set and empty means: latest, Automatic)
done
oc apply -f - <<YAML
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata: {name: parasol, namespace: $GNS}
spec:
  project: default
  destination: {server: https://kubernetes.default.svc, namespace: $NS}
  source:
    repoURL: $(q "$REPO_URL")
    targetRevision: $(q "$REPO_REVISION")
    path: gitops/bootstrap
    helm:
      valuesObject:
        keycloakInstance: $KC
        env:$VALS
  # The release pipeline promotes a release onto these two Applications (images, replicas): a sync keeps the live pin.
  ignoreDifferences:
    - {group: argoproj.io, kind: Application, name: env-secured, jsonPointers: [/spec/source/kustomize/images, /spec/source/kustomize/replicas]}
    - {group: argoproj.io, kind: Application, name: env-secured-tools, jsonPointers: [/spec/source/kustomize/images, /spec/source/kustomize/replicas]}
  # No automated sync: every sync runs every step, so a sync starts only from install.sh.
  syncPolicy:
    syncOptions: [RespectIgnoreDifferences=true]
YAML
if [ -n "$(oc get application parasol -n $GNS -o jsonpath='{.operation}')" ]; then echo "a sync is already running: watching it"
else
  oc patch application parasol -n $GNS --type merge \
    -p '{"operation":{"initiatedBy":{"username":"install.sh"},"sync":{"syncStrategy":{"hook":{}}}}}' >/dev/null
  echo "sync started"
fi

echo "==> Watching (every 30 s): Argo CD console https://$(oc get route openshift-gitops-server -n $GNS -o jsonpath='{.spec.host}')/applications/$GNS/parasol"
STEPS="image operators secrets keycloak rhoai images identities maas supply-chain demo release assistant status"
last=""
while :; do
  op="$(oc get application parasol -n $GNS -o jsonpath='{.operation.sync}')"
  phase="$(oc get application parasol -n $GNS -o jsonpath='{.status.operationState.phase}')"
  line=""
  for s in $STEPS; do
    st="$(oc get job install-$s -n $NS -o jsonpath='{.status.succeeded}/{.status.failed}/{.status.active}' 2>/dev/null || true)"
    case "$st" in 1/*) line="$line $s:done";; */1/*) line="$line $s:FAILED";; */*/1) line="$line $s:running"; cur=$s;; esac
  done
  msg="$(date +%T) ${phase:-Pending}:${line:- starting}"
  [ -n "${cur:-}" ] && msg="$msg | $(oc logs job/install-$cur -n $NS --tail=1 2>/dev/null | cut -c1-120)"
  [ "$msg" = "$last" ] || echo "$msg"; last="$msg"; cur=""
  if [ -z "$op" ] && [ "$phase" = Succeeded ]; then
    oc logs job/install-status -n $NS 2>/dev/null || true
    w="$(for s in $STEPS; do oc logs job/install-$s -n $NS 2>/dev/null | grep -A1 '^WARN:' | grep -v '^--$' || true; done)"
    [ -n "$w" ] && printf '\nFinished with warnings (each: what, then the command to re-run):\n%s\n' "$w"
    exit 0
  fi
  if [ -z "$op" ] && { [ "$phase" = Failed ] || [ "$phase" = Error ]; }; then
    echo "Install stopped: $(oc get application parasol -n $GNS -o jsonpath='{.status.operationState.message}')"
    for s in $STEPS; do
      [ "$(oc get job install-$s -n $NS -o jsonpath='{.status.failed}' 2>/dev/null)" = 1 ] || continue
      echo "--- step $s failed, last lines:"; oc logs job/install-$s -n $NS --tail=30 2>/dev/null || true
      echo "Fix the cause, then re-run: ./install.sh (all steps) or ./install.sh --step $s (this step only)"
    done
    exit 1
  fi
  sleep 30
done
