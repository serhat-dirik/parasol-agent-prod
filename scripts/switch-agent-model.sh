#!/usr/bin/env bash
# Switch the agent model (the model both portals run), or the personal assistant's model, on an installed cluster,
# without reinstalling.
#   scripts/switch-agent-model.sh <model-id> [--role agent|assistant] [--endpoint URL] [--free-only] [--dry-run]
#     <model-id>     upstream model id at the endpoint (AGENT_MODEL, or ASSISTANT_MODEL), e.g. llama-scout-17b
#     --role         agent (default) or assistant (both of Marcus's personal assistants, Showcase 4)
#     --endpoint     OpenAI-compatible base URL ending in /v1 (AGENT_ENDPOINT or ASSISTANT_ENDPOINT); default: install.env,
#                    else the current one
#     --free-only    agent only: switch only the unsecured portal (parasol-free); the secured side keeps the released model
#     --dry-run      print what would change, change nothing
#   AGENT_KEY / ASSISTANT_KEY (environment or install.env) is the endpoint's API key; needed only when the key changes.
#   Never printed.
#
# Full switch (default), in the order bootstrap.sh uses:
#   1 upstream key Secrets: maas-upstream-agent (MaaS) and parasol-free/maas-credentials (free portal)
#   2 the Argo CD Applications that carry the agent model, rendered from gitops/bootstrap/apps exactly as bootstrap does
#     (platform-rhoai: MaaS ExternalModel/MaaSModelRef renamed to the new model, the old ones pruned; env-free and
#     env-secured: agent-config model; platform-guardrails and platform-guardrails-nemo: MaaS URL and NeMo judge model)
#   3 the guard tier's subscriptions (gitops/platform/maas-tiers, applied by bootstrap, not by Argo)
#   4 the release evaluation's model (Secret parasol-build/maas-eval-agent-key: model + endpoint; same key)
#   5 portal restarts (they read the model from agent-config at start-up), then AGENT_MODEL/AGENT_ENDPOINT in
#     install.env, so a later ./bootstrap.sh keeps the switch
# Not covered (backlog item 6, release side): the secured portal switches at once, before a release evaluated the new
# model; the release gate's model-alone bar (env-secured parasol.example/model-only-baseline) was measured on the
# previous model, so the first release on the new model can fail that condition.
#
# --role assistant, in the order bootstrap.sh uses:
#   1 MaaS: ExternalModel/MaaSModelRef assistant-<model> (gitops/platform/maas-tiers, as bootstrap renders it; upstream key
#     Secret maas-upstream-assistant only with ASSISTANT_KEY), subscriptions parasol-tier-assistant(-free) and
#     MaaSAuthPolicy parasol-tier-access renamed to it, the old assistant-<model> objects deleted. The MaaS keys of the
#     owners and of the unsecured assistant stay valid.
#   2 unsecured: MODEL in Secret parasol-assistant-free/assistant-model (its key stays) and a restart of
#     deploy/assistant-marcus (fresh state; its sidecar re-adds the night job)
#   3 secured: scripts/assistant-provision.sh for every provisioned owner (CronJobs workspace-sticky-<owner>): provider
#     profile, sandbox policy and OpenClaw configuration on the new model; a Stopped sandbox is started. Needs the
#     openshell CLI 0.1.7.
#   4 ASSISTANT_MODEL/ASSISTANT_ENDPOINT in install.env
#   Qwen only: both OpenClaw configurations (gitops/envs/assistant-{free,secured}/openclaw.json) set
#   compat.thinkingFormat qwen-chat-template and thinkingDefault off; for a model of another family, remove or adapt
#   both before the switch.
set -euo pipefail
cd "$(dirname "$0")/.."

usage() { sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
NEW_MODEL="" NEW_ENDPOINT="" FREE_ONLY=0 DRY=0 ROLE=agent
while [ $# -gt 0 ]; do
  case "$1" in
    --role) ROLE="${2:?}"; shift 2; case "$ROLE" in agent|assistant) ;; *) usage;; esac;;
    --endpoint) NEW_ENDPOINT="${2:?}"; shift 2;;
    --free-only) FREE_ONLY=1; shift;;
    --dry-run) DRY=1; shift;;
    -h|--help) usage;;
    -*) usage;;
    *) [ -z "$NEW_MODEL" ] || usage; NEW_MODEL="$1"; shift;;
  esac
done
[ -n "$NEW_MODEL" ] || usage
[ "$ROLE" = agent ] || [ $FREE_ONLY = 0 ] || usage

ENVF="${INSTALL_ENV:-install.env}"
if [ -f "$ENVF" ]; then set -a; . "./${ENVF#./}"; set +a; fi
for t in oc kustomize envsubst python3 curl jq; do command -v $t >/dev/null || { echo "$t is required" >&2; exit 1; }; done

# Same derivations as bootstrap.sh
dns_name() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g' | cut -c1-63 | sed -E 's/^-+|-+$//g'; }
host() { echo "$1" | sed -E 's#https?://([^/:]+).*#\1#'; }
port() { local p; p="$(echo "$1" | sed -nE 's#https?://[^/:]+:([0-9]+).*#\1#p')"; echo "${p:-443}"; }
cmval() { oc get cm agent-config -n "$1" -o jsonpath="{.data.$2}" 2>/dev/null || true; }
asec() { oc get secret assistant-model -n parasol-assistant-free -o jsonpath="{.data.$1}" 2>/dev/null | base64 -d || true; }
# amodel targetModel|endpoint: the assistant model on the cluster (the ExternalModel of subscription parasol-tier-assistant)
amodel() {
  local n; n="$(oc get maassubscription parasol-tier-assistant -n models-as-a-service -o jsonpath='{.spec.modelRefs[0].name}' 2>/dev/null || true)"
  [ -z "$n" ] || oc get externalmodels.maas.opendatahub.io "$n" -n models-as-a-service -o jsonpath="{.spec.$1}" 2>/dev/null || true
}
run() { if [ $DRY = 1 ]; then echo "  [dry run] $*" >&2; else "$@"; fi; }
apply() { if [ $DRY = 1 ]; then oc apply --dry-run=server -f - | sed 's/^/  [dry run] /'; else oc apply -f -; fi; }
setvar() { if grep -q "^$1=" "$ENVF"; then sed -i.bak "s#^$1=.*#$1=\"$2\"#" "$ENVF" && rm -f "$ENVF.bak"; else printf '%s="%s"\n' "$1" "$2" >> "$ENVF"; fi; }
# preflight <endpoint> <key> <model>: the endpoint lists the model (skipped without a key)
preflight() {
  if [ -z "$2" ]; then echo "WARN: no key: no preflight, and the key Secrets are left as they are (same key assumed)"; return; fi
  local f; f="$(mktemp)"
  if curl -skf -m 20 -H "Authorization: Bearer $2" "${1%/}/models" -o "$f"; then
    python3 - "$3" "$f" <<'PY' || { rm -f "$f"; exit 1; }
import json, sys
ids = [m.get("id") for m in json.load(open(sys.argv[2])).get("data", [])]
if sys.argv[1] not in ids:
    sys.exit(f"the endpoint does not list {sys.argv[1]}; it lists: {', '.join(i for i in ids if i)}")
print(f"preflight: the endpoint lists {sys.argv[1]}")
PY
  else
    echo "WARN: could not list the endpoint's models (key or URL wrong?); continuing"
  fi
  rm -f "$f"
}
# rename_ref <kind/name> <old> <new>: rename a model in a live MaaS object's modelRefs
rename_ref() {
  oc get "$1" -n models-as-a-service -o json | python3 -c '
import json, sys
o = json.load(sys.stdin); old, new = sys.argv[1], sys.argv[2]
for m in o["spec"].get("modelRefs", []):
    if m.get("name") == old: m["name"] = new
for k in ("resourceVersion", "uid", "creationTimestamp", "generation", "managedFields"): o["metadata"].pop(k, None)
o.pop("status", None); print(json.dumps(o))' "$2" "$3" | apply
}

if [ "$ROLE" = assistant ]; then
  OLD_MODEL="$(amodel targetModel)" OLD_ENDPOINT="https://$(amodel endpoint)"
  [ -n "$OLD_MODEL" ] || { echo "subscription parasol-tier-assistant has no assistant model: is the assistant installed?" >&2; exit 1; }
  export ASSISTANT_MODEL="$NEW_MODEL" ASSISTANT_ENDPOINT="${NEW_ENDPOINT:-${ASSISTANT_ENDPOINT:-$OLD_ENDPOINT}}"
  export ASSISTANT_MODEL_NAME="$(dns_name "assistant-$ASSISTANT_MODEL")" ASSISTANT_HOST="$(host "$ASSISTANT_ENDPOINT")"
  OLD_NAME="$(dns_name "assistant-$OLD_MODEL")"
  OWNERS="$(oc get cronjob -n parasol-assistants -l parasol.io/owner -o jsonpath='{range .items[*]}{.metadata.labels.parasol\.io/owner}{"\n"}{end}' | sort -u | xargs)"
  echo "assistant model: $OLD_MODEL @ $(host "$OLD_ENDPOINT")  ->  $ASSISTANT_MODEL @ $ASSISTANT_HOST (MaaS name $ASSISTANT_MODEL_NAME)"
  echo "secured owners: ${OWNERS:-none}$([ $DRY = 1 ] && echo ', dry run')"
  preflight "$ASSISTANT_ENDPOINT" "${ASSISTANT_KEY:-}" "$ASSISTANT_MODEL"

  echo "== 1 MaaS: $ASSISTANT_MODEL_NAME on parasol-tier-assistant"
  if [ -n "${ASSISTANT_KEY:-}" ]; then
    oc -n models-as-a-service create secret generic maas-upstream-assistant --from-literal=api-key="$ASSISTANT_KEY" \
      --dry-run=client -o yaml | apply >/dev/null
    run oc -n models-as-a-service label secret maas-upstream-assistant inference.llm-d.ai/ipp-managed=true --overwrite >/dev/null
    echo "key Secret maas-upstream-assistant $([ $DRY = 1 ] && echo "(dry run)" || echo written)"
  fi
  kustomize build gitops/platform/maas-tiers | envsubst '$ASSISTANT_HOST $ASSISTANT_MODEL $ASSISTANT_MODEL_NAME' | python3 -c '
import sys, yaml
docs = [d for d in yaml.safe_load_all(sys.stdin) if d and d["kind"] in ("ExternalModel", "MaaSModelRef") and d["metadata"]["name"] == sys.argv[1]]
if len(docs) != 2: sys.exit("gitops/platform/maas-tiers: no ExternalModel/MaaSModelRef " + sys.argv[1])
print(yaml.safe_dump_all(docs, sort_keys=False))' "$ASSISTANT_MODEL_NAME" | apply
  # wait_ref <condition>: the new MaaSModelRef's condition True within 3 min (RuntimeReady: upstream healthy; Ready: also
  # paired with a subscription and an auth policy)
  wait_ref() {
    [ $DRY = 0 ] || return 0
    for i in $(seq 1 36); do
      [ "$(oc get maasmodelref "$ASSISTANT_MODEL_NAME" -n models-as-a-service \
        -o jsonpath="{.status.conditions[?(@.type==\"$1\")].status}" 2>/dev/null || true)" = True ] && return 0
      echo "$(date +%T) MaaSModelRef $ASSISTANT_MODEL_NAME: $1 not yet"; sleep 5
    done
    return 1
  }
  wait_ref RuntimeReady || { echo "MaaSModelRef $ASSISTANT_MODEL_NAME: upstream not healthy after 3 min; nothing else changed" >&2; exit 1; }
  for o in maassubscription/parasol-tier-assistant maassubscription/parasol-tier-assistant-free maasauthpolicy/parasol-tier-access; do
    oc get "$o" -n models-as-a-service >/dev/null 2>&1 || { echo "$o not on the cluster: skipped"; continue; }   # older installs
    rename_ref "$o" "$OLD_NAME" "$ASSISTANT_MODEL_NAME"
  done
  wait_ref Ready || { echo "MaaSModelRef $ASSISTANT_MODEL_NAME not Ready after 3 min; $OLD_NAME kept" >&2; exit 1; }
  if [ "$OLD_NAME" != "$ASSISTANT_MODEL_NAME" ]; then
    run oc delete maasmodelrefs.maas.opendatahub.io/"$OLD_NAME" externalmodels.maas.opendatahub.io/"$OLD_NAME" \
      -n models-as-a-service --ignore-not-found --wait=false
  fi

  echo "== 2 unsecured assistant (parasol-assistant-free)"
  if [ "$(asec MODEL)" = "$ASSISTANT_MODEL_NAME" ]; then
    echo "Secret assistant-model already on $ASSISTANT_MODEL_NAME: not restarted"
  else
    data="{\"data\": {\"MODEL\": \"$(printf '%s' "$ASSISTANT_MODEL_NAME" | base64)\"}}"
    if [ $DRY = 1 ]; then echo "  [dry run] oc patch secret assistant-model -n parasol-assistant-free (MODEL=$ASSISTANT_MODEL_NAME)"
    else oc patch secret assistant-model -n parasol-assistant-free --type merge -p "$data" >/dev/null; fi
    run oc rollout restart deploy/assistant-marcus -n parasol-assistant-free >/dev/null
    run oc rollout status deploy/assistant-marcus -n parasol-assistant-free --timeout=300s
    if [ $DRY = 0 ]; then
      for i in $(seq 1 24); do   # 4 min: the sidecar adds the night job once OpenClaw is up
        oc logs deploy/assistant-marcus -c night-job -n parasol-assistant-free 2>/dev/null | grep -q 'night job set' && break; sleep 10
      done
      oc logs deploy/assistant-marcus -c night-job -n parasol-assistant-free 2>/dev/null | grep -q 'night job set' \
        && echo "assistant-marcus restarted on $ASSISTANT_MODEL, night job set" \
        || echo "WARN: assistant-marcus restarted, night job not confirmed yet (oc logs deploy/assistant-marcus -c night-job)"
    fi
  fi

  echo "== 3 secured assistants: ${OWNERS:-none}"
  for o in $OWNERS; do
    if [ $DRY = 1 ]; then echo "  [dry run] ASSISTANT_MODEL_NAME=$ASSISTANT_MODEL_NAME scripts/assistant-provision.sh $o"
    elif command -v openshell >/dev/null; then ASSISTANT_MODEL_NAME="$ASSISTANT_MODEL_NAME" scripts/assistant-provision.sh "$o"
    else echo "WARN: openshell CLI 0.1.7 not on PATH: run ASSISTANT_MODEL_NAME=$ASSISTANT_MODEL_NAME scripts/assistant-provision.sh $o"; fi
  done

  if [ $DRY = 0 ] && [ -f "$ENVF" ]; then
    setvar ASSISTANT_MODEL "$ASSISTANT_MODEL"; setvar ASSISTANT_ENDPOINT "$ASSISTANT_ENDPOINT"
    echo "$ENVF: ASSISTANT_MODEL and ASSISTANT_ENDPOINT updated (a later ./bootstrap.sh keeps the switch)"
  fi
  echo
  echo "Done: assistant model $ASSISTANT_MODEL. Back: scripts/switch-agent-model.sh $OLD_MODEL --role assistant$([ "$(host "$OLD_ENDPOINT")" = "$ASSISTANT_HOST" ] || echo " --endpoint $OLD_ENDPOINT")"
  exit 0
fi

OLD_MODEL=$(cmval parasol-free model); OLD_ENDPOINT=$(cmval parasol-free endpoint)
[ -n "$OLD_MODEL" ] || { echo "parasol-free/agent-config not found: is the demo installed?" >&2; exit 1; }
export AGENT_MODEL="$NEW_MODEL"
export AGENT_ENDPOINT="${NEW_ENDPOINT:-${AGENT_ENDPOINT:-$OLD_ENDPOINT}}"
export AGENT_MODEL_NAME="$(dns_name "$AGENT_MODEL")" AGENT_HOST="$(host "$AGENT_ENDPOINT")" AGENT_PORT="$(port "$AGENT_ENDPOINT")"
OLD_NAME="$(dns_name "$OLD_MODEL")"
SECURED_MODEL=$(cmval parasol-secured model)

echo "agent model: $OLD_MODEL @ $(host "$OLD_ENDPOINT")  ->  $AGENT_MODEL @ $AGENT_HOST (MaaS name $AGENT_MODEL_NAME)"
echo "scope: $([ $FREE_ONLY = 1 ] && echo 'free portal only' || echo 'whole installation')$([ $DRY = 1 ] && echo ', dry run')"
if [ "$AGENT_MODEL" = "$OLD_MODEL" ] && [ "$AGENT_ENDPOINT" = "$OLD_ENDPOINT" ] && { [ $FREE_ONLY = 1 ] || [ "$SECURED_MODEL" = "$AGENT_MODEL" ]; }; then
  echo "nothing to change"; exit 0
fi

# Preflight: the endpoint lists the model (needs the key; skipped without it).
preflight "$AGENT_ENDPOINT" "${AGENT_KEY:-}" "$AGENT_MODEL"

# The Argo CD Applications, rendered as bootstrap.sh renders them; the values bootstrap had are read from the cluster.
export CLUSTER_DOMAIN="$(oc get dns cluster -o jsonpath='{.spec.baseDomain}')"
export REPO_URL="$(oc get application env-free -n openshift-gitops -o jsonpath='{.spec.source.repoURL}')"
export REPO_REVISION="$(oc get application env-free -n openshift-gitops -o jsonpath='{.spec.source.targetRevision}')"
realm=$(oc get application env-secured -n openshift-gitops -o json | python3 -c '
import json, sys, yaml
for p in json.load(sys.stdin)["spec"]["source"]["kustomize"].get("patches", []):
    for op in yaml.safe_load(p["patch"]) or []:
        if op.get("path") == "/data/realmUrl": print(op["value"])')
export KEYCLOAK_INTERNAL_URL="${KEYCLOAK_INTERNAL_URL:-${realm%/realms/parasol}}"
export JUDGE_MODEL="${JUDGE_MODEL:-gpt-oss-120b}"; export JUDGE_MODEL_NAME="$(dns_name "$JUDGE_MODEL")"
export JUDGE_HOST="${JUDGE_HOST:-$(host "${JUDGE_ENDPOINT:-$(oc get externalmodel "$JUDGE_MODEL_NAME" -n models-as-a-service -o jsonpath='https://{.spec.endpoint}/v1')}")}"
APPS_ENV='$CLUSTER_DOMAIN $REPO_URL $REPO_REVISION $AGENT_ENDPOINT $AGENT_MODEL $AGENT_MODEL_NAME $AGENT_HOST $AGENT_PORT $JUDGE_MODEL $JUDGE_MODEL_NAME $JUDGE_HOST $KEYCLOAK_INTERNAL_URL'
for v in CLUSTER_DOMAIN REPO_URL REPO_REVISION KEYCLOAK_INTERNAL_URL JUDGE_HOST; do
  [ -n "${!v}" ] || { echo "could not determine $v (set it, or put it in $ENVF)" >&2; exit 1; }
done
if [ $FREE_ONLY = 1 ]; then APPS="env-free"
else APPS="env-free env-secured platform-rhoai platform-guardrails platform-guardrails-nemo"; fi

echo "== 1 keys"
if [ -n "${AGENT_KEY:-}" ]; then
  oc -n parasol-free create secret generic maas-credentials --from-literal=GENAI_API_KEY="$AGENT_KEY" \
    --dry-run=client -o yaml | apply >/dev/null
  if [ $FREE_ONLY = 0 ]; then
    oc -n models-as-a-service create secret generic maas-upstream-agent --from-literal=api-key="$AGENT_KEY" \
      --dry-run=client -o yaml | apply >/dev/null
    run oc -n models-as-a-service label secret maas-upstream-agent inference.llm-d.ai/ipp-managed=true --overwrite >/dev/null
  fi
  echo "key Secrets written"
else
  echo "unchanged (no AGENT_KEY)"
fi

echo "== 2 Argo CD Applications: $APPS"
kustomize build gitops/bootstrap/apps | envsubst "$APPS_ENV" | python3 -c '
import sys, yaml
keep = set(sys.argv[1].split())
docs = [d for d in yaml.safe_load_all(sys.stdin) if d and d.get("kind") == "Application" and d["metadata"]["name"] in keep]
missing = keep - {d["metadata"]["name"] for d in docs}
if missing: sys.exit("not in gitops/bootstrap/apps: " + ", ".join(sorted(missing)))
print(yaml.safe_dump_all(docs, sort_keys=False))' "$APPS" | apply
for a in $APPS; do run oc annotate application "$a" -n openshift-gitops argocd.argoproj.io/refresh=normal --overwrite >/dev/null; done

if [ $FREE_ONLY = 0 ]; then
  echo "== 3 guard tier subscriptions (gitops/platform/maas-tiers)"
  if [ -n "${GUARD_ENDPOINT:-}" ]; then
    # Assistant objects only with ASSISTANT_ENDPOINT; without it they are filtered out of the render (older install.env)
    ASSISTANT_MODEL="${ASSISTANT_MODEL:-$(amodel targetModel)}"; export ASSISTANT_MODEL="${ASSISTANT_MODEL:-qwen38-27b}"; export ASSISTANT_MODEL_NAME="$(dns_name "assistant-$ASSISTANT_MODEL")" ASSISTANT_HOST="$(host "${ASSISTANT_ENDPOINT:-}")"
    [ -n "${ASSISTANT_ENDPOINT:-}" ] || echo "ASSISTANT_ENDPOINT not set: the assistant model and tier are not applied"
    export GUARD_MODEL="${GUARD_MODEL:-granite-guardian-3-1-8b}"; export GUARD_MODEL_NAME="$(dns_name "$GUARD_MODEL")" GUARD_HOST="$(host "$GUARD_ENDPOINT")"
    kustomize build gitops/platform/maas-tiers | envsubst '$GUARD_HOST $GUARD_MODEL $GUARD_MODEL_NAME $AGENT_MODEL_NAME $ASSISTANT_HOST $ASSISTANT_MODEL $ASSISTANT_MODEL_NAME' \
      | python3 -c '
import sys, yaml
no = not sys.argv[1]; name = sys.argv[2]; out = []
for d in yaml.safe_load_all(sys.stdin):
    if not d: continue
    if no:
        if d["metadata"]["name"] in (name, "parasol-tier-assistant", "parasol-tier-assistant-free"): continue
        sp = d.get("spec", {})
        if "modelRefs" in sp: sp["modelRefs"] = [r for r in sp["modelRefs"] if r["name"] != name]
    out.append(d)
print(yaml.safe_dump_all(out, sort_keys=False))' "${ASSISTANT_ENDPOINT:-}" "$ASSISTANT_MODEL_NAME" | apply
  else   # no install.env: rename the agent model in the live tier objects' modelRefs
    for o in maassubscription/parasol-tier-prod maassubscription/parasol-tier-guard maasauthpolicy/parasol-tier-access; do
      rename_ref "$o" "$OLD_NAME" "$AGENT_MODEL_NAME"
    done
  fi

  echo "== 4 release evaluation model (parasol-build/maas-eval-agent-key)"
  if oc get secret maas-eval-agent-key -n parasol-build >/dev/null 2>&1; then
    GW=https://maas-default-gateway-openshift-default.openshift-ingress.svc.cluster.local
    data=$(python3 -c 'import base64, json, sys; print(json.dumps({"data": {"model": base64.b64encode(sys.argv[1].encode()).decode(),
      "endpoint": base64.b64encode(sys.argv[2].encode()).decode()}}))' "$AGENT_MODEL_NAME" "$GW/models-as-a-service/$AGENT_MODEL_NAME/v1")
    run oc patch secret maas-eval-agent-key -n parasol-build --type merge -p "$data" >/dev/null
    echo "eval model: $AGENT_MODEL_NAME (same parasol-eval key)"
  else
    echo "not present (scripts/maas-eval-key.sh creates it)"
  fi
fi

echo "== 5 roll out"
if [ $DRY = 0 ]; then
  for i in $(seq 1 30); do   # wait (5 min) until Argo applied the new agent-config
    f=$(cmval parasol-free model); s=$(cmval parasol-secured model)
    [ "$f" = "$AGENT_MODEL" ] && { [ $FREE_ONLY = 1 ] || [ "$s" = "$AGENT_MODEL" ]; } && break
    echo "$(date +%T) waiting for Argo CD to sync agent-config (free: $f, secured: $s)"; sleep 10
  done
fi
run oc rollout restart deploy/portal -n parasol-free >/dev/null
[ $FREE_ONLY = 1 ] || run oc rollout restart deploy/portal -n parasol-secured >/dev/null
echo "portals restarted; guardrails-proxy and NeMo roll out when Argo CD applies their changed spec"
if [ $FREE_ONLY = 0 ] && [ $DRY = 0 ] && [ -f "$ENVF" ]; then
  setvar AGENT_MODEL "$AGENT_MODEL"; setvar AGENT_ENDPOINT "$AGENT_ENDPOINT"
  echo "$ENVF: AGENT_MODEL and AGENT_ENDPOINT updated (a later ./bootstrap.sh keeps the switch)"
fi

cat <<EOF

Done: agent model $AGENT_MODEL$([ $FREE_ONLY = 1 ] && echo ' (free portal only)').
Next:
  - scripts/regression.sh            the showcases on the new model (the unsecured beats need tool calls, and
                                     Showcase 2's payout needs a model that follows the injected note)
$([ $FREE_ONLY = 1 ] || echo "  - RERUN=1 scripts/pipeline-runs.sh --wait   evaluate a release on the new model. The model-alone bar was
                                     measured on $OLD_MODEL: a gate failure on that condition is expected
                                     until the release side handles a model change (backlog item 6)")
  - back: scripts/switch-agent-model.sh $OLD_MODEL$([ "$(host "$OLD_ENDPOINT")" = "$AGENT_HOST" ] || echo " --endpoint $OLD_ENDPOINT")$([ $FREE_ONLY = 1 ] && echo ' --free-only')
EOF
