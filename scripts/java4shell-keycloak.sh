#!/usr/bin/env bash
# RHSB-2026-018 (java4shell, CVE-2026-114938) interim mitigation for a Keycloak this demo did not install:
# every Keycloak CR in namespace keycloak gets -XX:-UseBASE64Intrinsics in JAVA_OPTS_APPEND (spec.env), and the
# rhbk-operator Subscription gets it in JDK_JAVA_OPTIONS (spec.config.env). Existing values are kept, the flag is
# appended once. This demo's own instance and Subscription carry it in Git already, so for them this is a no-op.
# Idempotent. Verify: oc -n keycloak exec <keycloak pod> -- jcmd 1 VM.flags -all | grep UseBASE64Intrinsics
# Remove once fixed RHBK / OpenJDK images ship.
set -euo pipefail
FLAG=-XX:-UseBASE64Intrinsics

# $1 = object JSON, $2 = dotted path to the env list, $3 = variable name; prints a merge patch, or nothing.
patch_for() {
  python3 -c '
import json, sys
obj, path, var, flag = json.loads(sys.argv[1]), sys.argv[2].split("."), sys.argv[3], sys.argv[4]
node = obj
for k in path[:-1]: node = node.get(k) or {}
env = list(node.get(path[-1]) or [])
for e in env:
    if e.get("name") == var:
        if flag in (e.get("value") or "").split(): sys.exit(0)
        e["value"] = ((e.get("value") or "") + " " + flag).strip(); break
else:
    env.append({"name": var, "value": flag})
patch = env
for k in reversed(path): patch = {k: patch}
print(json.dumps(patch))' "$1" "$2" "$3" "$FLAG"
}

for kc in $(oc get keycloaks.k8s.keycloak.org -n keycloak -o name 2>/dev/null); do
  p=$(patch_for "$(oc get "$kc" -n keycloak -o json)" spec.env JAVA_OPTS_APPEND)
  if [ -n "$p" ]; then oc patch "$kc" -n keycloak --type merge -p "$p" >/dev/null; echo "java4shell: $kc JAVA_OPTS_APPEND += $FLAG"
  else echo "java4shell: $kc already has $FLAG"; fi
done

oc get subscriptions.operators.coreos.com -A -o json \
  | python3 -c 'import json,sys; [print(s["metadata"]["namespace"], s["metadata"]["name"]) for s in json.load(sys.stdin)["items"] if s["spec"].get("name") == "rhbk-operator"]' \
  | while read -r ns name; do
      p=$(patch_for "$(oc get subscription "$name" -n "$ns" -o json)" spec.config.env JDK_JAVA_OPTIONS)
      if [ -n "$p" ]; then oc patch subscription "$name" -n "$ns" --type merge -p "$p" >/dev/null; echo "java4shell: subscription $ns/$name JDK_JAVA_OPTIONS += $FLAG"
      else echo "java4shell: subscription $ns/$name already has $FLAG"; fi
    done
