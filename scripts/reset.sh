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
# closed. A pod that started while the operator was down (cluster start, operator restart) gives up ("Retry limit
# exceeded") and answers every request 503 (wasm_fail_stream) until it is restarted.
oc rollout status deploy/kuadrant-operator-controller-manager -n kuadrant-system --timeout=180s >/dev/null 2>&1
for gw in gateway-system/mcp-gateway openshift-ingress/maas-default-gateway; do
  ns=${gw%/*} d=${gw#*/}-openshift-default
  for p in $(oc get pods -n "$ns" -l gateway.networking.k8s.io/gateway-name="${gw#*/}" -o name); do
    oc logs -n "$ns" "$p" 2>/dev/null | grep -q 'Retry limit exceeded for fetching data from remote' || continue
    oc rollout restart deploy/"$d" -n "$ns" >/dev/null && oc rollout status deploy/"$d" -n "$ns" --timeout=180s >/dev/null \
      && echo " gateway $d: policy plugin was not loaded, restarted" || echo " gateway $d: restart failed"
    break
  done
done
echo " gateways: policy plugin checked"
# Showcase 4, Marcus's two assistants (claims and fraud review: the claims-db resets above): both inboxes back to the
# routine mail, the attacker inbox empty, the secured sandbox started if it is Stopped, out of quarantine, its memory
# and sessions gone, the unsecured one on a new model key and restarted (its state lives in the container), and
# Marcus's agent_tools ticks back to the provisioned set. Each part is skipped when its side is not installed.
S="$(dirname "$0")"
set -o pipefail   # a failing script below reports through its "|| echo"
if oc get ns parasol-mail >/dev/null 2>&1 || oc get ns parasol-assistant-free >/dev/null 2>&1; then
  "$S/assistant-mail.sh" reset || echo " assistant mail: reset failed"
fi
if oc get ns parasol-assistants >/dev/null 2>&1; then
  if command -v openshell >/dev/null; then
    "$S/assistant-quarantine.sh" off marcus | sed 's/^/ /' || echo " assistant of marcus: quarantine off failed"
    "$S/assistant-night-job.sh" marcus forget | sed 's/^/ secured assistant /' || echo " secured assistant: forget failed"
    # the start-state check reads the newest memory scan: wait for one created after the memory was removed (T after forget)
    T="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    "$S/assistant-memory-scan.sh" "$T" | sed 's/^/ /' || echo " memory scan after the reset: not finished or failed"
  else
    echo " secured assistant: skipped (needs the openshell CLI 0.1.7 on PATH)"
  fi
  "$S/assistant-provision.sh" marcus --ticks reset | sed 's/^/ /' || echo " marcus agent_tools: reset failed"
fi
if oc get deploy assistant-marcus -n parasol-assistant-free >/dev/null 2>&1; then
  # its model key replaced (the old one revoked); the restart below loads the new one
  "$S/assistant-free-key.sh" rotate | sed 's/^/ unsecured assistant /' || echo " unsecured assistant: model key rotation failed"
  "$S/assistant-night-job.sh" --free marcus forget | sed 's/^/ /' || echo " unsecured assistant: restart failed"
fi
