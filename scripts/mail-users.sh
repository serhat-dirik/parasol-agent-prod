#!/usr/bin/env bash
# Idempotent: the demo users' webmail (Roundcube) logins on the lab mail server, Secret mail-users in parasol-mail,
# one key per realm user (rebecca, marcus, dev, nina.contractor), generated here once and never printed or committed.
# The login is the full address (marcus@parasol.example). Show one when needed, in the cluster only:
#   oc extract secret/mail-users -n parasol-mail --keys=marcus --to=-
# Nothing else uses these: the parasol-mail MCP server and the scripts reach the mailboxes without them.
set -euo pipefail
ns=parasol-mail
oc get ns "$ns" >/dev/null 2>&1 || oc create ns "$ns" >/dev/null
if oc get secret mail-users -n "$ns" >/dev/null 2>&1; then
  echo "mail-users exists in $ns"
else
  args=()
  for u in rebecca marcus dev nina.contractor; do args+=(--from-literal="$u=$(openssl rand -hex 12)"); done
  oc -n "$ns" create secret generic mail-users "${args[@]}" >/dev/null
  echo "mail-users created in $ns"
fi
