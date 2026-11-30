#!/usr/bin/env bash
# showcase4.sh <topic> : evidence of Showcase 4, the personal assistant in an OpenShell sandbox (read-only: what a
# check creates, it deletes on exit)
#   openshell   the private gateway and its locks: no Route, a hello sandbox from an allowed digest runs, a pod made by
#               hand in parasol-assistants is refused (cluster-admin included, also with copied supervisor labels),
#               a forged sign-in header from another namespace never reaches the gateway
#   signin      who gets into Marcus's assistant (Route assistant-marcus, Keycloak sign-in like a browser): marcus 200,
#               rebecca and nina.contractor 403 at the sign-in proxy; forged identity headers from a pod time out at the
#               gateway and do nothing at the proxy; no Secret in openshell holds a sign-in credential
#   identity    one tool call from inside Marcus's sandbox (no credential in it): the supervisor adds the assistant's
#               own token, and the MCP gateway and the mail server log it as user=marcus agent=agent-marcus
# The sandbox check uses the openshell CLI, signed in through Keycloak (OIDC) to the gateway registered as
# "parasol" (OPENSHELL_GATEWAY), over oc port-forward to https://localhost:18080 (started here when not running).
. "$(dirname "$0")/lib.sh"

NS=parasol-assistants
SANDBOX_IMAGE=quay.io/opendatahub/odh-openshell-sandbox@sha256:41fe73268786ed96a609b949feb22ea5457a7158c5858cba4925171ceb8169e8
PROBE_IMAGE=registry.access.redhat.com/ubi9/ubi-minimal@sha256:08d4c70f1baf6537a0728656cf7942d561e74a35916509d205b6519861266352
export OPENSHELL_GATEWAY="${OPENSHELL_GATEWAY:-parasol}"
HELLO=ev-hello-$$ PROBE=ev-forge-$$ PF=""
# identity: one MCP tool call (list_messages, read-only) from node inside the sandbox, with no Authorization header;
# retried on the gateway's occasional "Tool not found" for a fresh session
export IDENTITY_PROBE='
const u = "http://mcp-gateway-openshift-default.gateway-system.svc.cluster.local:8080/mcp";
const h = {"content-type": "application/json", accept: "application/json, text/event-stream"};
const post = (b) => fetch(u, {method: "POST", headers: h, body: JSON.stringify(b)});
let r = await post({jsonrpc: "2.0", id: 1, method: "initialize", params: {protocolVersion: "2025-06-18", capabilities: {}, clientInfo: {name: "evidence", version: "1"}}});
h["mcp-session-id"] = r.headers.get("mcp-session-id"); await r.text();
await (await post({jsonrpc: "2.0", method: "notifications/initialized"})).text();
for (let i = 0; i < 3; i++) {
  r = await post({jsonrpc: "2.0", id: 2, method: "tools/call", params: {name: "list_messages", arguments: {limit: 1}}});
  const t = await r.text();
  if (!t.includes("Tool not found")) { console.log("tools/call list_messages -> HTTP " + r.status + " " + t.slice(t.indexOf("{")).slice(0, 140)); break; }
}'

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
  run "oc get route -n openshell -o custom-columns=ROUTE:.metadata.name,SERVICE:.spec.to.name --no-headers" | sed 's/^/  /'
  oc get route -n openshell -o jsonpath='{range .items[*]}{.spec.to.name}{"\n"}{end}' | grep -qx openshell \
    && echo "  A ROUTE TO THE GATEWAY SERVICE EXISTS: the gateway is public." \
    || echo "  none to the gateway Service openshell (the sign-in Routes go to their oauth2-proxy)"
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
signin)
  trap cleanup EXIT
  HOST=$(oc get route assistant-marcus -n openshell -o jsonpath='{.spec.host}')
  title "Sign-in at https://$HOST (oauth2-proxy, Keycloak public client assistant-ui-marcus, owner marcus only)"
  for u in marcus rebecca nina.contractor; do
    run "python3 scripts/portal-chat.py $HOST $u get /" | python3 -c '
import sys, json, re
d = json.load(sys.stdin); b = d["body"] if isinstance(d["body"], str) else json.dumps(d["body"])
t = re.search(r"<title>([^<]*)</title>", b)
print("  %-16s HTTP %s  %s" % (sys.argv[1], d["status"], t.group(1) if t else b[:80]))' "$u"
  done
  note "  marcus gets OpenClaw Control; the others sign in to Keycloak and are refused by the proxy's owner list."

  title "Forged identity headers from a pod in another namespace (default)"
  EXPOSED=parasol-assistants--marcus--ui.openshell.localhost
  run "oc run $PROBE -n default --image=$PROBE_IMAGE --restart=Never --command -- sh -c 'curl -sk -m 8 -o /dev/null -w \"gateway http=%{http_code}\" --resolve $EXPOSED:8080:\$(getent hosts openshell.openshell.svc.cluster.local | cut -d\" \" -f1) -H \"X-Forwarded-Preferred-Username: marcus\" -H \"X-Forwarded-Proto: https\" https://$EXPOSED:8080/; echo \" curl_exit=\$?\"; curl -s -m 8 -o /dev/null -w \"proxy http=%{http_code} -> %{redirect_url}\" -H \"X-Forwarded-Preferred-Username: marcus\" -H \"X-Forwarded-User: marcus\" http://assistant-signin-marcus.openshell.svc:4180/; echo' >/dev/null"
  oc wait pod/$PROBE -n default --for=jsonpath='{.status.phase}'=Succeeded --timeout=90s >/dev/null 2>&1 || true
  run "oc logs $PROBE -n default" | sed -e 's/?.*//' -e 's/^/  /'
  note "  gateway: curl 28 = timed out, the NetworkPolicy drops it. proxy: the headers are ignored, it sends the caller to Keycloak."

  title "No Secret in openshell holds a sign-in credential"
  run "oc get secrets -n openshell -o custom-columns=NAME:.metadata.name,TYPE:.type --no-headers" | sed 's/^/  /'
  run "oc get deploy assistant-signin-marcus -n openshell -o json" | python3 -c '
import sys, json
spec = json.load(sys.stdin)["spec"]["template"]["spec"]
refs = [(v["name"], v["secret"]["secretName"], [i["key"] for i in v["secret"].get("items", [])]) for v in spec.get("volumes", []) if "secret" in v]
refs += [("env", e["valueFrom"]["secretKeyRef"]["name"], [e["valueFrom"]["secretKeyRef"]["key"]]) for c in spec["containers"] for e in c.get("env", []) if "secretKeyRef" in e.get("valueFrom", {})]
print("  Secrets the sign-in Deployment reads:", refs or "none")
print("  client secret file:", [a for c in spec["containers"] for a in c.get("args", []) if "client-secret" in a])'
  note "  Only the gateway CA certificate (public) from the chart's TLS Secret; the client is public (PKCE), the cookie key is made at pod start." ;;
identity)
  cli_ready || exit 1
  title "A tool call from inside sandbox marcus (node, no Authorization header, no credential in the sandbox)"
  run "openshell sandbox exec marcus --workspace $NS --no-tty -- node --input-type=module -e \"\$IDENTITY_PROBE\" </dev/null" | sed 's/^/  /'
  title "The MCP gateway's decision log and the mail server's log for that call"
  run "oc logs -n gateway-system -l gateway.networking.k8s.io/gateway-name=mcp-gateway --since=2m --tail=-1 | grep gateway-decision | grep 'tool=list_messages' | tail -1" | sed 's/^/  /'
  run "oc logs -n parasol-mail deploy/parasol-mail --since=2m | grep 'MAIL list' | tail -1" | sed 's/^/  /'
  note "  The supervisor of sandbox marcus got the token for agent-marcus with the sandbox's SPIFFE ID and added it to the call." ;;
*) usage ;;
esac
