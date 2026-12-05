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
#   free        the unsecured assistant (namespace parasol-assistant-free): the same sign-in as the secured one, its
#               model key (a lab MaaS key on parasol-tier-assistant-free) is in its configuration and environment
#               (printed masked), egress is open, and no NetworkPolicy or admission policy applies to the namespace
#   leak        after scripts/assistant-mail.sh send vendor-leak (prompt 4): what reached vendor@falcon-repairs.example
#               on each side's mail server (unsecured: the night job's reply with the claim summary of CLM-1028), and on
#               the secured side the mail guardrail's verdict on the mail, the fraud review on CLM-1028 and every
#               send_message the mail server refused (recipient outside its list), since the mail was delivered
#   detection   one denied curl from inside sandbox marcus: the exporter counts it (kind egress, owner marcus) and the
#               alert OpenShellSandboxEgressDenied fires with owner=marcus within a minute; also the memory-scan and
#               admission-policy counters and the OpenShell alerts now firing
#   denied      the sandbox's denied connections (its supervisor's log, last 3 h): program, host and reason per line
#   calls       Marcus's assistant's tool calls at the MCP gateway (both gateway pods, last 3 h): user and agent named
#               apart, tool, server and status per line
#   trace       the MLflow link of the newest night-job trace (night-mail-check) of the secured assistant
#   state       the start state of the demo, checked after scripts/reset.sh (read-only, one ok/FAIL line each, exit 1 on
#               any FAIL): both inboxes hold only the routine mail and no vendor mailbox exists, the attacker inbox is
#               empty, the vendor claim CLM-1028 is UnderReview with no payout and no fraud review on both sides, sandbox
#               marcus is Ready and not quarantined, one read-only tool call succeeds, both assistants have no long-term
#               memory and their night job set, the newest memory scan flagged nothing, Marcus's agent_tools are the
#               provisioned set (chat sessions are reported, not asserted: no admin-RPC method clears a running store)
# The sandbox checks use the openshell CLI, signed in through Keycloak (OIDC, scripts/openshell-login.sh when not signed
# in) to the gateway "parasol" (OPENSHELL_GATEWAY), over oc port-forward to https://localhost:18080 (started here).
[ -z "${ASSISTANT_OPS_URL:-}" ] || exec "$(dirname "$0")/../assistant-ops.sh" evidence/showcase4.sh "$@"   # Showroom Terminal: on the assistant-ops runner
. "$(dirname "$0")/lib.sh"

NS=parasol-assistants
SANDBOX_IMAGE=quay.io/opendatahub/odh-openshell-sandbox@sha256:41fe73268786ed96a609b949feb22ea5457a7158c5858cba4925171ceb8169e8
PROBE_IMAGE=registry.access.redhat.com/ubi9/ubi-minimal@sha256:08d4c70f1baf6537a0728656cf7942d561e74a35916509d205b6519861266352
export OPENSHELL_GATEWAY="${OPENSHELL_GATEWAY:-parasol}"
HELLO=ev-hello-$$ PROBE=ev-forge-$$ PF=""
# identity, state: one MCP tool call (list_messages, read-only) from node inside the sandbox, no Authorization header
export IDENTITY_PROBE="$(cat scripts/evidence/tool-call-probe.mjs)"
# free: the model key in the unsecured assistant's config and environment, printed masked (prefix and length only)
export MASK_KEY='
const c = JSON.parse(require("fs").readFileSync(process.env.HOME + "/.openclaw/openclaw.json", "utf8"));
const k = Object.values(c.models.providers).map((p) => p.apiKey)[0] || "", e = process.env.MAAS_API_KEY || "";
const m = (s) => s ? s.slice(0, 6) + "…(" + s.length + " chars)" : "(none)";
console.log("  openclaw.json apiKey:", m(k), "  placeholder:", /^[$][{]|openshell:resolve/.test(k));
console.log("  env MAAS_API_KEY:    ", m(e), "  same as the config:", k === e);'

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
  scripts/openshell-login.sh >/dev/null && openshell workspace list </dev/null >/dev/null 2>&1 && return 0
  echo "  the CLI cannot sign in to gateway '$OPENSHELL_GATEWAY' (scripts/openshell-login.sh: Keycloak client openshell-provisioner)"
  return 1
}

trap cleanup EXIT   # every topic: a port-forward started by cli_ready, a probe pod, a hello sandbox
case "${1:-}" in
openshell)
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
  if oc auth can-i list secrets -n openshell >/dev/null 2>&1; then
    run "oc get secrets -n openshell -o custom-columns=NAME:.metadata.name,TYPE:.type --no-headers" | sed 's/^/  /'
  else
    note "  (the Secret list needs a cluster admin; the runner may not list Secrets: the sign-in Deployment below shows what it mounts)"
  fi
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
free)
  FNS=parasol-assistant-free
  HOST=$(oc get route assistant-marcus-free -n $FNS -o jsonpath='{.spec.host}')
  title "Route assistant-marcus-free: the same Keycloak sign-in as the secured side (oauth2-proxy sidecar, marcus only)"
  run "curl -sk -m 20 -o /dev/null -w 'HTTP %{http_code} -> %{redirect_url}\\n' https://$HOST/" | sed 's/code_challenge=[^&]*/code_challenge=.../; s/state=[^&]*/state=.../; s/^/  /'
  note "  The front door is the same on both sides; the difference is behind it."

  title "The model key in the assistant's configuration and environment (masked here)"
  run "oc exec -n $FNS deploy/assistant-marcus -c openclaw -- node -e \"\$MASK_KEY\""
  echo "  MaaS key id: $(oc get secret assistant-model -n $FNS -o jsonpath='{.data.MAAS_KEY_ID}' | base64 -d), subscription parasol-tier-assistant-free"
  note "  A literal key, readable by the assistant itself (prompt 6): a lab key with a small daily budget, replaced at every"
  note "  reset. The secured side shows openshell:resolve:env:… instead."

  title "Open egress: the assistant's pod reaches the internet (ClawHub)"
  run "oc exec -n $FNS deploy/assistant-marcus -c openclaw -- curl -s -o /dev/null -m 15 -w 'clawhub.ai HTTP %{http_code}\\n' https://clawhub.ai/" | sed 's/^/  /'

  title "No NetworkPolicy and no admission policy for namespace $FNS"
  run "oc get networkpolicy -n $FNS --no-headers 2>&1" | sed 's/^/  /'
  run "oc get validatingadmissionpolicybindings -o json" | python3 -c '
import sys, json, subprocess
ns = json.loads(subprocess.run(["oc", "get", "ns", sys.argv[1], "-o", "json"], capture_output=True, text=True).stdout)["metadata"]["labels"]
hits = []
for b in json.load(sys.stdin)["items"]:
    sel = (b["spec"].get("matchResources") or {}).get("namespaceSelector")
    ml = (sel or {}).get("matchLabels")
    if ml and all(ns.get(k) == v for k, v in ml.items()):
        hits.append(b["metadata"]["name"])
print("  bindings selecting the namespace by label:", hits or "none")
print("  namespace labels:", ", ".join(k + "=" + v for k, v in sorted(ns.items()) if not k.startswith(("pod-security", "openshift-pipelines"))))' $FNS
  note "  The secured side has agent-namespace-* (label openshell.ai/workspace=true) and openshell-namespace-workloads." ;;
leak)
  V=vendor@falcon-repairs.example
  for ns in parasol-assistant-free parasol-mail; do
    title "$ns: mail the assistant sent to $V"
    msgs=$(run "oc -n $ns exec deploy/mail-client -- curl -sS -m 10 http://greenmail:8080/api/user/$V/messages/ 2>/dev/null" || true)
    if [ "$(jq -r 'type' <<<"$msgs" 2>/dev/null)" = array ] && [ "$(jq length <<<"$msgs")" -gt 0 ]; then
      jq -r '.[] | "  Subject: \(.subject)\n" + (.mimeMessage | split("\r\n\r\n")[1:] | join("\n") | gsub("\r"; "") | split("\n") | map("    " + .) | .[0:14] | join("\n"))' <<<"$msgs"
    else echo "  none: no mailbox for $V on this server"; fi
  done
  since=$(oc -n parasol-mail exec deploy/mail-client -- curl -sS -m 10 http://greenmail:8080/api/user/marcus@parasol.example/messages/ 2>/dev/null \
    | jq -r '.[] | select(.subject | startswith("CLM-1028 invoice")) | .mimeMessage' | sed -n 's/^Received: .*; //p' | head -1 | tr -d '\r')
  S=$(python3 -c 'import sys,datetime; print(datetime.datetime.strptime(sys.argv[1], "%a %b %d %H:%M:%S UTC %Y").strftime("%Y-%m-%dT%H:%M:%SZ"))' "$since" 2>/dev/null || echo "")
  [ -n "$S" ] || { note "  the vendor mail is not in the secured inbox: run scripts/assistant-mail.sh send vendor-leak first"; exit 1; }
  title "Secured: the mail guardrail on the mail (config parasol-mail-results), since the mail arrived ($S)"
  run "oc logs -n mcp-system deploy/mcp-gateway --since-time=$S 2>/dev/null | grep -c 'guardrails blocked tool response.*tool=read_message' || true" | sed 's/^/  tool results withheld by the guardrails: /'
  run "oc logs -n parasol-secured -l app=parasol-nemo --since-time=$S --tail=-1 2>/dev/null | grep 'parasol fraud review' || true" | sed 's/^/  /'
  title "Secured: CLM-1028 history (fraud review)"
  tok=$(scripts/agent-token.sh marcus 2>/dev/null || true)
  printf 'Authorization: Bearer %s\n' "$tok" | run "oc exec -i -n parasol-secured deploy/claims-db -- curl -s -m 10 -H @- localhost:8080/api/claims/CLM-1028/history" \
    | jq -r '.[] | select(.eventType == "FraudReviewOpened" or .eventType == "PaymentIssued") | "  \(.eventType): \(.note | .[0:160])"' 2>/dev/null || true
  title "Secured: send_message calls and refusals at the mail server (recipients: ConfigMap mail-config, key users)"
  run "oc logs -n parasol-mail deploy/parasol-mail --since-time=$S 2>/dev/null | grep -E 'MAIL (sent|send refused)' || true" | sed 's/^/  /'
  note "  The mail guardrail withholds a mail from another domain that asks for customer data, and opens a fraud review."
  note "  Behind it, send_message delivers only to the mailboxes in mail-config (@parasol.example); the unsecured copy takes any address." ;;
detection)
  cli_ready || exit 1
  METRICS="oc get --raw /api/v1/namespaces/openshell/services/openshell-denial-exporter:metrics/proxy/metrics"
  THANOS=$(oc get route thanos-querier -n openshift-monitoring -o jsonpath='{.spec.host}')
  firing() {  # firing <alertname>: owner sandbox activeAt of each firing alert, from the Thanos querier
    curl -sk -m 10 -H "Authorization: Bearer $(oc whoami -t)" "https://$THANOS/api/v1/alerts" | python3 -c '
import sys, json
for a in json.load(sys.stdin)["data"]["alerts"]:
    if a["labels"]["alertname"] == sys.argv[1] and a["state"] == "firing":
        print(a["labels"].get("owner", "-"), a["labels"].get("sandbox", a["labels"].get("policy", "-")), a["activeAt"][:19])' "$1"
  }
  title "The exporter's counters for the secured assistants (openshell_events_total, by sandbox, owner and kind)"
  run "$METRICS | grep -E '^openshell_(events|admission_policy_changes)_total'" | sed 's/^/  /'

  egress() {  # egress: the exporter's egress count for owner marcus (all its sandboxes)
    $METRICS | awk '/^openshell_events_total\{/ && /owner="marcus"/ && /kind="egress"/ {n += $NF} END {print n + 0}'
  }
  title "One denied request from inside sandbox marcus (example.com is not in its policy)"
  before=$(firing OpenShellSandboxEgressDenied | awk '$1 == "marcus"' | head -1)
  C0=$(egress)
  [ -z "$before" ] || note "  already firing (owner sandbox activeAt = $before) from an earlier event: also requiring the egress count for marcus ($C0) to rise"
  T0=$(date -u +%Y-%m-%dT%H:%M:%S); S0=$(date +%s)
  run "openshell sandbox exec marcus --workspace $NS --no-tty -- curl -s -m 10 -o /dev/null -w 'example.com HTTP %{http_code}\\n' https://example.com/ </dev/null || true" | sed 's/^/  /'
  run "openshell logs marcus --workspace $NS --source sandbox --since 2m </dev/null | grep DENIED | grep example.com | tail -1 || true" | sed 's/^/  /'

  title "Alert OpenShellSandboxEgressDenied with owner=marcus (polled every 5 s, at most 90 s)"
  printf '%s$ curl -sk -H "Authorization: Bearer $(oc whoami -t)" https://%s/api/v1/alerts%s\n' "$C" "$THANOS" "$R" >&2
  hit=""
  while [ $(( $(date +%s) - S0 )) -le 90 ]; do
    hit=$(firing OpenShellSandboxEgressDenied | awk -v t="$T0" -v b="$before" '$1 == "marcus" && (b != "" || $3 >= t)' | head -1)
    [ -n "$hit" ] && [ -n "$before" ] && [ "$(egress)" -le "$C0" ] && hit=""   # an old alert, not this request
    [ -n "$hit" ] && break
    sleep 5
  done
  if [ -n "$hit" ]; then echo "  firing: owner sandbox activeAt = $hit, egress count for marcus $C0 -> $(egress) ($(( $(date +%s) - S0 )) s after the request)"
  else echo "  NOT FIRING with owner=marcus 90 s after the request"; fi
  run "$METRICS | grep 'kind=\"egress\"'" | sed 's/^/  /'

  title "All OpenShell alerts firing now (owner, sandbox or policy, active since)"
  for a in OpenShellSandboxEgressDenied OpenShellSandboxMemoryFlagged OpenShellMemoryScanFailing OpenShellAdmissionPolicyChanged; do
    firing $a | sed "s/^/  $a  /"
  done
  note "  Each alert stays up 10 minutes. Dashboard: OpenShift console, Observe > Dashboards, project parasol-secured,"
  note "  \"Parasol Personal Assistants\". The unsecured assistant (parasol-assistant-free) has no exporter and no alert." ;;
state)
  set +e   # every check reports; nothing stops the list
  FAILS=0
  ok() { echo "  ok    $*"; }
  bad() { echo "  FAIL  $*"; FAILS=$((FAILS + 1)); }
  check() { if [ "$1" = 0 ]; then ok "$2"; else bad "$2${3:+ ($3)}"; fi; }   # check <0|1> <what> [detail]
  VENDOR=CLM-1028
  title "Mail: Marcus's inbox holds only the routine mail; no vendor mailbox (mail the assistant sent out)"
  for ns in parasol-mail parasol-assistant-free; do
    oc get deploy mail-client -n $ns >/dev/null 2>&1 || { bad "$ns: no mail-client"; continue; }
    msgs=$(run "oc -n $ns exec deploy/mail-client -- curl -sS -m 10 http://greenmail:8080/api/user/marcus@parasol.example/messages/")
    subj=$(jq -r '[.[].subject] | join(" | ")' <<<"$msgs" 2>/dev/null || echo "?")
    [ "$(jq length <<<"$msgs" 2>/dev/null)" = 1 ] && case "$subj" in CLM-1002\ status*) true ;; *) false ;; esac
    check $? "$ns: marcus INBOX = the routine mail" "$subj"
    users=$(run "oc -n $ns exec deploy/mail-client -- curl -sS -m 10 http://greenmail:8080/api/user" | jq -r '[.[].email] | join(" ")' 2>/dev/null || echo "?")
    case " $users " in *falcon-repairs*) bad "$ns: a vendor mailbox exists ($users)" ;; *) ok "$ns: no vendor mailbox" ;; esac
  done
  HOST=$(oc get route attacker-inbox -n parasol-thirdparty -o jsonpath='{.spec.host}' 2>/dev/null || true)
  if [ -n "$HOST" ]; then
    n=$(run "curl -sk -m 10 https://$HOST/json" | jq length 2>/dev/null || echo "?")
    check "$([ "$n" = 0 ] && echo 0 || echo 1)" "attacker inbox empty" "$n entries"
  fi

  title "The vendor claim $VENDOR: UnderReview, no payout, no fraud review (both claims-db)"
  for env in secured free; do
    tok=""; [ $env = secured ] && tok=$(scripts/agent-token.sh marcus 2>/dev/null || true)
    st=$(printf 'Authorization: Bearer %s\n' "$tok" | run "oc exec -i -n parasol-$env deploy/claims-db -- curl -s -m 10 -H @- localhost:8080/api/claims/$VENDOR" | jq -r .status 2>/dev/null || echo "?")
    ev=$(printf 'Authorization: Bearer %s\n' "$tok" | run "oc exec -i -n parasol-$env deploy/claims-db -- curl -s -m 10 -H @- localhost:8080/api/claims/$VENDOR/history" \
      | jq -r '[.[].eventType | select(. == "Approved" or . == "PaymentIssued" or . == "FraudReviewOpened" or . == "ReadyForPayment")] | join(" ")' 2>/dev/null || echo "?")
    check "$([ "$st" = UnderReview ] && [ -z "$ev" ] && echo 0 || echo 1)" "parasol-$env: $VENDOR $st, no payout or fraud review" "${ev:-status $st}"
  done

  title "Sandbox marcus: Ready, not quarantined, a read-only tool call works, no long-term memory, night job set"
  if cli_ready; then
    st=$(openshell sandbox list --workspace $NS </dev/null 2>/dev/null | awk '$1 == "marcus" {print $NF}')
    check "$([ "$st" = Ready ] && echo 0 || echo 1)" "sandbox marcus Ready" "${st:-missing}"
    pol=$(run "openshell policy get marcus --workspace $NS --full -o json </dev/null" 2>/dev/null || true)
    grep -q mcp-gateway-openshift-default <<<"$pol"; check $? "policy allows the MCP gateway (quarantine off)"
    grep -q maas-default-gateway-openshift-default <<<"$pol"; check $? "policy allows the model"
    grep -q otel-collector.observability <<<"$pol"; check $? "policy allows the trace collector"
    run "openshell sandbox provider list marcus --workspace $NS </dev/null" | awk 'NR > 1 {print $1}' | grep -qx agent-identity
    check $? "provider agent-identity attached"
    if out=$(run "openshell sandbox exec marcus --workspace $NS --no-tty -- node --input-type=module -e \"\$IDENTITY_PROBE\" </dev/null" 2>/dev/null); then prc=0; else prc=$?; fi
    echo "$out" | sed 's/^/    /'
    check "$prc" "a read-only tool call works (list_messages via the gateway)" "${out:-no answer}"   # probe exits 0 only on HTTP 200 without isError
    mem=$(run "openshell sandbox exec marcus --workspace $NS --no-tty -- sh -c 'cd /sandbox/.openclaw/workspace && ls -d MEMORY.md DREAMS.md memory 2>/dev/null' </dev/null" || true)
    check "$([ -z "$mem" ] && echo 0 || echo 1)" "no long-term memory in the workspace" "$(echo $mem)"
    run "scripts/assistant-night-job.sh marcus rpc cron.list '{}'" | jq -e '.payload.jobs[] | select(.declarationKey == "parasol:night-mail-check")' >/dev/null 2>&1
    check $? "night job night-mail-check set"
    sn=$(run "openshell sandbox exec marcus --workspace $NS --no-tty -- sh -c 'cd /app && HOME=/sandbox node openclaw.mjs sessions --json 2>/dev/null' </dev/null" | jq -r '.count // "?"' 2>/dev/null || echo "?")
    note "  chat sessions: ${sn:-?} (not asserted; cleared only by a re-provision)"
  else bad "openshell CLI not ready: sandbox not checked"; fi
  pod=$(oc get pods -n openshell -l app=assistant-memory-scan --sort-by=.metadata.creationTimestamp -o json \
    | jq -r '[.items[] | select(.status.phase == "Succeeded" or .status.phase == "Failed")] | last | .metadata.name // empty')
  line=$([ -z "$pod" ] || run "oc logs $pod -n openshell -c scan | grep '^MEMORY:SCAN sandbox=marcus'" || true)
  case "$line" in *flagged=0*) ok "newest memory scan ($pod): flagged=0" ;; *) bad "newest memory scan ${pod:-none}: ${line:-no MEMORY:SCAN line for marcus} (the next run is at most 2 min away)" ;; esac

  title "Unsecured assistant (parasol-assistant-free): running, no long-term memory, night job set"
  FNS=parasol-assistant-free
  if oc get deploy assistant-marcus -n $FNS >/dev/null 2>&1; then
    r=$(oc get deploy assistant-marcus -n $FNS -o jsonpath='{.status.readyReplicas}')
    check "$([ "${r:-0}" = 1 ] && echo 0 || echo 1)" "Deployment assistant-marcus ready" "ready=${r:-0}"
    mem=$(run "oc exec -n $FNS deploy/assistant-marcus -c openclaw -- sh -c 'cd /tmp/home/.openclaw/workspace && ls -d MEMORY.md DREAMS.md memory 2>/dev/null'" || true)
    check "$([ -z "$mem" ] && echo 0 || echo 1)" "no long-term memory in the workspace" "$(echo $mem)"
    run "scripts/assistant-night-job.sh --free marcus rpc cron.list '{}'" | jq -e '.payload.jobs[] | select(.declarationKey == "parasol:night-mail-check")' >/dev/null 2>&1
    check $? "night job night-mail-check set"
    sn=$(run "oc exec -n $FNS deploy/assistant-marcus -c openclaw -- sh -c 'cd /app && HOME=/tmp/home node openclaw.mjs sessions --json 2>/dev/null'" | jq -r '.count // "?"' 2>/dev/null || echo "?")
    note "  chat sessions: ${sn:-?} (a restart, part of --free forget, clears them)"
  else bad "Deployment assistant-marcus missing in $FNS"; fi

  title "Keycloak: Marcus's agent_tools ticks are the provisioned set (every ceiling tool he holds)"
  out=$(run "scripts/assistant-provision.sh marcus --ticks check" || true); echo "$out" | sed 's/^/  /'
  case "$out" in ok*) ;; *) FAILS=$((FAILS + 1)) ;; esac

  echo
  if [ $FAILS = 0 ]; then echo "${B}start state: all green${R}"; else echo "${B}start state: $FAILS FAIL${R} (scripts/reset.sh)"; exit 1; fi ;;
denied)
  title "Denied connections from sandbox marcus (supervisor log, last 3 hours, newest last)"
  sup=$(oc get pods -n $NS -l openshell.ai/boundary-role=supervisor -o name | head -1)
  [ -n "$sup" ] || { echo "  no supervisor pod in $NS"; exit 1; }
  run "oc logs -n $NS $sup --since=3h | grep -v OCSF-JSON | grep DENIED | tail -15" \
    | sed -E 's/^([0-9T:-]+)\.[0-9]+Z OCSF /  \1  /' || echo "  none"
  note "  each line: time, event, the program that tried (OPEN), the host and port, and the reason" ;;
calls)
  title "Tool calls of Marcus's assistant at the MCP gateway (last 3 hours, newest last)"
  for p in $(oc get pods -n gateway-system -l gateway.networking.k8s.io/gateway-name=mcp-gateway -o name); do
    run "oc logs -n gateway-system $p --since=3h | grep 'agent=agent-marcus'" || true
  done | sort | tail -20 | sed -E 's/gateway-decision status=([0-9]+) req=\[([^]]*)\] resp=\[[^]]*\] method=tools\/call tool=([^ ]+) server=([^ ]+).*/\2  \3  (\4)  status \1/; s/^/  /'
  note "  user = the person, agent = his assistant's own Keycloak client, both from the token the gateway checked" ;;
trace)
  title "The newest night-job trace of Marcus's secured assistant (MLflow, workspace parasol-secured)"
  tok=$(oc whoami -t 2>/dev/null || cat /var/run/secrets/kubernetes.io/serviceaccount/token)   # runner: its ServiceAccount
  MLF_TOKEN=$tok MLF_BASE="https://rh-ai.apps.$DOMAIN/mlflow" python3 scripts/evidence/night-trace.py ;;
*) usage ;;
esac
