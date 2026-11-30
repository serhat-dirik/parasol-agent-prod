#!/usr/bin/env bash
# Idempotent: the webmail logins of the lab mail server, Secret mail-users in parasol-mail, one key per mailbox of
# ConfigMap mail-config (key users in gitops/envs/mail/kustomization.yaml, the one list). Demo logins: the password is
# the user name (marcus@parasol.example / marcus), like the realm parasol personas. Keys for new mailboxes are added,
# changed values reset, keys for removed ones dropped; GreenMail is restarted after a change.
# Nothing else uses these: the parasol-mail MCP server and the scripts reach the mailboxes without them.
set -euo pipefail
ns=parasol-mail
users=$(python3 -c 'import sys,yaml
k = yaml.safe_load(open(sys.argv[1]))
print(" ".join(l.split("=", 1)[1].replace(",", " ") for g in k["configMapGenerator"] if g["name"] == "mail-config"
               for l in g["literals"] if l.startswith("users=")))' "$(dirname "$0")/../gitops/envs/mail/kustomization.yaml")
[ -n "$users" ] || { echo "no mailboxes listed in gitops/envs/mail/kustomization.yaml (mail-config users)"; exit 1; }
oc get ns "$ns" >/dev/null 2>&1 || oc create ns "$ns" >/dev/null
args=(); for u in $users; do args+=(--from-literal="$u=$u"); done
new=$(oc -n "$ns" create secret generic mail-users "${args[@]}" --dry-run=client -o json | jq -c .data)
old=$(oc get secret mail-users -n "$ns" -o json 2>/dev/null | jq -c .data || true)
if [ "$new" = "$old" ]; then echo "mail-users in $ns: $users (password = user name)"; exit 0; fi
oc -n "$ns" create secret generic mail-users "${args[@]}" --dry-run=client -o yaml | oc apply -f - >/dev/null
echo "mail-users in $ns: $users (password = user name)"
if oc get deploy greenmail -n "$ns" >/dev/null 2>&1; then
  oc rollout restart deploy/greenmail -n "$ns" >/dev/null && oc rollout status deploy/greenmail -n "$ns" --timeout=180s >/dev/null
  echo "greenmail restarted (mailboxes are in memory: they start empty)"
fi
