#!/usr/bin/env bash
# Idempotent: the webmail logins of the lab mail server, Secret mail-users in parasol-mail, one key per mailbox of
# ConfigMap mail-config (key users in gitops/envs/mail/kustomization.yaml, the one list), password generated here once,
# never printed or committed. Keys for new mailboxes are added, keys for removed ones dropped; restart GreenMail after a
# change (oc rollout restart deploy/greenmail -n parasol-mail). The login is the full address (marcus@parasol.example).
# Show one when needed, in the cluster only:
#   oc extract secret/mail-users -n parasol-mail --keys=marcus --to=-
# Nothing else uses these: the parasol-mail MCP server and the scripts reach the mailboxes without them.
set -euo pipefail
ns=parasol-mail
users=$(python3 -c 'import sys,yaml
k = yaml.safe_load(open(sys.argv[1]))
print(" ".join(l.split("=", 1)[1].replace(",", " ") for g in k["configMapGenerator"] if g["name"] == "mail-config"
               for l in g["literals"] if l.startswith("users=")))' "$(dirname "$0")/../gitops/envs/mail/kustomization.yaml")
[ -n "$users" ] || { echo "no mailboxes listed in gitops/envs/mail/kustomization.yaml (mail-config users)"; exit 1; }
oc get ns "$ns" >/dev/null 2>&1 || oc create ns "$ns" >/dev/null
if ! oc get secret mail-users -n "$ns" >/dev/null 2>&1; then
  args=()
  for u in $users; do args+=(--from-literal="$u=$(openssl rand -hex 12)"); done
  oc -n "$ns" create secret generic mail-users "${args[@]}" >/dev/null
  echo "mail-users created in $ns: $users"
  exit 0
fi
have=$(oc get secret mail-users -n "$ns" -o json | jq -r '.data | keys[]')
for u in $users; do
  grep -qx "$u" <<<"$have" || { oc -n "$ns" patch secret mail-users --type merge -p "{\"stringData\":{\"$u\":\"$(openssl rand -hex 12)\"}}" >/dev/null; echo "mail-users: added $u"; }
done
for k in $have; do
  case " $users " in *" $k "*) ;; *) oc -n "$ns" patch secret mail-users --type json -p "[{\"op\":\"remove\",\"path\":\"/data/$k\"}]" >/dev/null; echo "mail-users: dropped $k";; esac
done
echo "mail-users in $ns: $users"
