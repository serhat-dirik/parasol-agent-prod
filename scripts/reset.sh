#!/usr/bin/env bash
# Put the claims data back between takes (both environments) and give the secured agent a fresh
# model allowance (Limitador keeps its token counters in memory; a restart clears them).
for ns in parasol-free parasol-secured; do
  oc exec -n $ns deploy/claims-db -- curl -s -X POST localhost:8080/admin/reset 2>/dev/null && echo " $ns reset" || echo " $ns: not running"
done
if [ "${1:-}" != "--keep-allowance" ]; then
  oc rollout restart deploy/limitador-limitador -n kuadrant-system >/dev/null \
    && oc rollout status deploy/limitador-limitador -n kuadrant-system --timeout=120s >/dev/null \
    && echo " model allowance reset" || echo " model allowance: Limitador restart failed"
fi
# Showcase 8: the bank's latest back to 1.4.2 (the unsecured side restarts on it) and out of the free assistant. The
# secured side needs nothing: it only ever runs what onboarding promoted.
if oc get istag currency-converter:1.4.2 -n parasol-build >/dev/null 2>&1; then
  [ "$(oc get istag currency-converter:latest -n parasol-build -o jsonpath='{.image.metadata.name}' 2>/dev/null)" = \
    "$(oc get istag currency-converter:1.4.2 -n parasol-build -o jsonpath='{.image.metadata.name}')" ] \
    && echo " the bank's latest: 1.4.2" || "$(dirname "$0")/tool-rugpull.sh" release 1.4.2 | head -1
  "$(dirname "$0")/tool-rugpull.sh" unplug
fi
# Showcase 5 operator switches: gateways back up, Parasol's MaaS subscriptions and users back on, both agents
# enabled (each a no-op when already so).
"$(dirname "$0")/kill-switch.sh" break-glass on >/dev/null && echo " gateways: on" || echo " gateways: kill-switch.sh break-glass on failed"
"$(dirname "$0")/kill-switch.sh" parasol on >/dev/null && echo " MaaS subscriptions: on" || echo " MaaS subscriptions: kill-switch.sh parasol on failed"
"$(dirname "$0")/kill-switch.sh" user --all on >/dev/null && echo " users: enabled" || echo " users: kill-switch.sh user --all on failed"
for a in claims-agent fraud-agent; do
  "$(dirname "$0")/agent-switch.sh" $a on >/dev/null && echo " $a: enabled" || echo " $a: agent-switch.sh on failed"
done
# Gateways: each gateway pod fetches Kuadrant's policy plugin from the operator once, at start; the plugin fails
# closed. A pod whose fetch failed (cluster start, operator restart) answers every request 503 (wasm_fail_stream)
# until it is replaced. A loaded plugin reports the Envoy stat wasmcustom.kuadrant.configs; a pod without it is
# replaced and checked again, up to three rounds (a replacement can miss the fetch too). Healthy pods are left alone.
# plugin_state <ns> <pod>: loaded | missing | unknown (the stat could not be read: that is not a missing plugin)
plugin_state() {
  local out; out=$(oc exec -n "$1" "$2" -- pilot-agent request GET 'stats?filter=wasmcustom.kuadrant.configs' 2>/dev/null) \
    || { echo unknown; return; }
  grep -q 'configs: [1-9]' <<<"$out" && echo loaded || echo missing
}
oc rollout status deploy/kuadrant-operator-controller-manager -n kuadrant-system --timeout=180s >/dev/null 2>&1
for gw in gateway-system/mcp-gateway openshift-ingress/maas-default-gateway; do
  ns=${gw%/*} d=${gw#*/}-openshift-default
  if [ "$(oc auth can-i create pods/exec -n "$ns" 2>/dev/null)" != yes ] || [ "$(oc auth can-i delete pods -n "$ns" 2>/dev/null)" != yes ]; then
    echo " gateway $d: policy plugin not checked (this account cannot read or replace gateway pods; a cluster admin's reset checks it)"
    continue
  fi
  for round in 1 2 3 4; do
    bad=$(for p in $(oc get pods -n "$ns" -l gateway.networking.k8s.io/gateway-name="${gw#*/}" -o name); do
            st=$(plugin_state "$ns" "$p")
            if [ "$st" = missing ]; then echo "$p"; elif [ "$st" = unknown ]; then echo " gateway $d: $p could not be checked" >&2; fi
          done)
    [ -z "$bad" ] && { echo " gateway $d: no pod without the policy plugin"; break; }
    [ "$round" = 4 ] && { echo " gateway $d: policy plugin still not loaded after 3 replacements: $bad"; break; }
    echo " gateway $d: policy plugin not loaded in" $bad", replacing"
    oc delete -n "$ns" $bad --timeout=120s >/dev/null
    oc rollout status deploy/"$d" -n "$ns" --timeout=180s >/dev/null; sleep 15
  done
done
# Showcase 4, Marcus's two assistants: scripts/assistant-reset.sh (in the Showroom Terminal, on the assistant-ops runner).
"$(dirname "$0")/assistant-reset.sh"
