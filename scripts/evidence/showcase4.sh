#!/usr/bin/env bash
# showcase4.sh <topic> : evidence of Showcase 4, the personal assistant in an OpenShell sandbox (read-only: what a
# check creates, it deletes on exit)
#   openshell   the private gateway and its locks: no Route, a hello sandbox from an allowed digest runs, a pod made by
#               hand in parasol-assistants is refused (cluster-admin included, also with copied supervisor labels),
#               a forged sign-in header from another namespace never reaches the gateway
# The sandbox check uses the openshell CLI, signed in through Keycloak (OIDC) to the gateway registered as
# "parasol" (OPENSHELL_GATEWAY), over oc port-forward to https://localhost:18080 (started here when not running).
. "$(dirname "$0")/lib.sh"

NS=parasol-assistants
SANDBOX_IMAGE=quay.io/opendatahub/odh-openshell-sandbox@sha256:41fe73268786ed96a609b949feb22ea5457a7158c5858cba4925171ceb8169e8
PROBE_IMAGE=registry.access.redhat.com/ubi9/ubi-minimal@sha256:08d4c70f1baf6537a0728656cf7942d561e74a35916509d205b6519861266352
export OPENSHELL_GATEWAY="${OPENSHELL_GATEWAY:-parasol}"
HELLO=ev-hello-$$ PROBE=ev-forge-$$ PF=""

cleanup() {
  oc delete pod "$PROBE" -n default --ignore-not-found --wait=false >/dev/null 2>&1 || true
  openshell sandbox delete "$HELLO" --workspace $NS </dev/null >/dev/null 2>&1 || true
  [ -z "$PF" ] || kill "$PF" 2>/dev/null || true
}

cli_ready() {  # port-forward to the gateway (if none) and a signed-in CLI
  command -v openshell >/dev/null || { echo "  openshell CLI 0.1.7 not on PATH"; return 1; }
  if ! curl -sk -m 3 -o /dev/null https://localhost:18080/; then
    oc port-forward -n openshell pod/openshell-0 18080:8080 >/dev/null 2>&1 & PF=$!
    for _ in 1 2 3 4 5 6 7 8 9 10; do curl -sk -m 2 -o /dev/null https://localhost:18080/ && break; sleep 1; done
  fi
  openshell workspace list </dev/null >/dev/null 2>&1 && return 0
  echo "  the CLI is not signed in to gateway '$OPENSHELL_GATEWAY'. Once:"
  echo "    openshell gateway add https://localhost:18080 --name $OPENSHELL_GATEWAY --oidc-issuer https://sso.apps.$DOMAIN/realms/parasol --oidc-client-id openshell-cli"
  echo "    oc get secret openshell-server-tls -n openshell -o jsonpath='{.data.ca\\.crt}' | base64 -d > \"\${XDG_CONFIG_HOME:-\$HOME/.config}/openshell/gateways/$OPENSHELL_GATEWAY/mtls/ca.crt\""
  echo "    openshell gateway login $OPENSHELL_GATEWAY     # browser, Keycloak realm parasol, a user with openshell-cli role openshell-admin"
  return 1
}

case "${1:-}" in
openshell)
  trap cleanup EXIT
  title "No Route to the gateway; ingress only through NetworkPolicy openshell-gateway-private"
  run "oc get route -n openshell -o name" | sed 's/^/  /'
  [ -n "$(oc get route -n openshell -o name)" ] && echo "  A ROUTE EXISTS: the gateway is public." || echo "  none"
  run "oc get networkpolicy openshell-gateway-private -n openshell -o json" | python3 -c '
import sys, json
for r in json.load(sys.stdin)["spec"]["ingress"]:
    for f in r["from"]:
        print("  from", json.dumps(f.get("namespaceSelector", {}).get("matchLabels", "this namespace")),
              json.dumps(f.get("podSelector", {}).get("matchLabels", {})), "ports", [p["port"] for p in r["ports"]])'

  title "A hello sandbox from an allowed digest runs (openshell CLI, OIDC, workspace $NS)"
  if cli_ready; then
    run "openshell sandbox create --workspace $NS --name $HELLO --from $SANDBOX_IMAGE --policy gitops/platform/openshell/policy-quarantine.yaml --no-auto-providers --no-tty --detach -- sleep infinity </dev/null 2>&1 | grep -m1 Created"
    for _ in $(seq 1 24); do
      [ "$(openshell sandbox list --workspace $NS </dev/null 2>/dev/null | awk -v n=$HELLO '$1 == n {print $NF}')" = Ready ] && break; sleep 5; done
    run "openshell sandbox list --workspace $NS </dev/null | awk 'NR == 1 || \$1 == \"$HELLO\"'" | sed 's/^/  /'
    run "oc get pods -n $NS -o json" | python3 -c '
import sys, json
for p in json.load(sys.stdin)["items"]:
    o = (p["metadata"].get("ownerReferences") or [{}])[0].get("name", "")
    if p["metadata"]["name"] == sys.argv[1] or o == sys.argv[1]:
        print("  %-52s %-8s %s" % (p["metadata"]["name"], p["status"]["phase"], ", ".join(c["image"] for c in p["spec"]["containers"])))' "$HELLO"
  fi

  title "A pod made by hand in $NS is refused, cluster-admin included (admission policy agent-namespace-pods)"
  run "oc auth can-i create pods -n $NS" | sed 's/^/  RBAC says: /'
  run "oc run ev-by-hand -n $NS --image=$SANDBOX_IMAGE --restart=Never --dry-run=server -- sleep 1 2>&1" | sed 's/^/  /' || true
  note "  Same pod with the supervisor labels copied (the gateway NetworkPolicy trusts them):"
  run "oc run ev-fake-supervisor -n $NS --image=quay.io/opendatahub/odh-openshell-supervisor@sha256:35439d54c17e032cd7600cb9e7472e574cdbc2ec9d69b053d3ff95c6edd173e2 --labels=openshell.ai/boundary-role=supervisor,openshell.ai/component=supervisor,openshell.ai/managed-by=openshell,openshell.ai/gateway-id=openshell --restart=Never --dry-run=server -- sleep 1 2>&1" | sed 's/^/  /' || true
  run "oc get validatingadmissionpolicybinding agent-namespace-pods-workspaces -o jsonpath='{.spec.matchResources.namespaceSelector.matchLabels}'" | sed 's/^/  bound to namespaces labelled /'; echo

  title "A forged sign-in header from another namespace (default) never reaches the gateway"
  run "oc run $PROBE -n default --image=$PROBE_IMAGE --restart=Never --command -- sh -c 'curl -sk -m 8 -o /dev/null -w \"http=%{http_code}\" -H \"X-Forwarded-Preferred-Username: marcus\" https://openshell.openshell.svc:8080/; echo \" curl_exit=\$?\"' >/dev/null"
  oc wait pod/$PROBE -n default --for=jsonpath='{.status.phase}'=Succeeded --timeout=90s >/dev/null 2>&1 || true
  out=$(run "oc logs $PROBE -n default"); echo "  $out"
  case "$out" in *curl_exit=28*) note "  curl 28 = timed out: the NetworkPolicy drops it before the gateway sees a request." ;;
                 *) echo "  NOT a timeout: the gateway is reachable from outside the allowed pods." ;; esac ;;
*) usage ;;
esac
