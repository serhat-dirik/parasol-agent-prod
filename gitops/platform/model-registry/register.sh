#!/usr/bin/env bash
# Register the demo's four external models (agent, guard, judge, assistant; each with its own version, served by MaaS) in the
# OpenShift AI Model Registry parasol-model-registry. Idempotent (re-running refreshes metadata). Run as cluster-admin
# (or any identity that can create the SA/Job). Agent versions are MLflow agent versions, written by the release pipeline.
#
#   gitops/platform/model-registry/register.sh
#
set -euo pipefail
: "${AGENT_ENDPOINT:?export the install contract (AGENT_ENDPOINT, AGENT_MODEL) or source scripts/load-credentials.sh}"
export AGENT_MODEL="${AGENT_MODEL:-qwen3-14b}" JUDGE_MODEL="${JUDGE_MODEL:-gpt-oss-120b}" GUARD_MODEL="${GUARD_MODEL:-granite-guardian-3-1-8b}"
export ASSISTANT_MODEL="${ASSISTANT_MODEL:-gpt-oss-120b}"
dns_name() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g' | cut -c1-63 | sed -E 's/^-+|-+$//g'; }
export AGENT_MODEL_NAME="${AGENT_MODEL_NAME:-$(dns_name "$AGENT_MODEL")}" GUARD_MODEL_NAME="${GUARD_MODEL_NAME:-$(dns_name "$GUARD_MODEL")}" \
  JUDGE_MODEL_NAME="${JUDGE_MODEL_NAME:-$(dns_name "$JUDGE_MODEL")}" GUARD_ENDPOINT="${GUARD_ENDPOINT:-}" JUDGE_ENDPOINT="${JUDGE_ENDPOINT:-}"
export ASSISTANT_MODEL_NAME="${ASSISTANT_MODEL_NAME:-$(dns_name "assistant-$ASSISTANT_MODEL")}" ASSISTANT_ENDPOINT="${ASSISTANT_ENDPOINT:-}"
NS=observability
DIR="$(cd "$(dirname "$0")" && pwd)"

oc apply -f "$DIR/rbac.yaml"
oc -n "$NS" delete configmap parasol-model-registrar --ignore-not-found
oc -n "$NS" create configmap parasol-model-registrar \
  --from-file=register-model.py="$DIR/register-model.py"
oc -n "$NS" delete job parasol-model-registrar --ignore-not-found
CLUSTER_DOMAIN="${CLUSTER_DOMAIN:-$(oc get dns cluster -o jsonpath='{.spec.baseDomain}')}" \
  envsubst '$AGENT_MODEL $JUDGE_MODEL $AGENT_ENDPOINT $AGENT_MODEL_NAME $GUARD_MODEL $GUARD_MODEL_NAME $GUARD_ENDPOINT $JUDGE_MODEL_NAME $JUDGE_ENDPOINT $ASSISTANT_MODEL $ASSISTANT_MODEL_NAME $ASSISTANT_ENDPOINT $CLUSTER_DOMAIN' < "$DIR/register-job.yaml" | oc apply -f -
oc -n "$NS" wait --for=condition=complete job/parasol-model-registrar --timeout=180s
oc -n "$NS" logs job/parasol-model-registrar
