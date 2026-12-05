#!/usr/bin/env bash
# assistant-chat.sh <owner> "<message>" : one chat turn with <owner>'s secured assistant, as the owner, in a session of
# its own; prints the answer. OpenClaw's chat completions endpoint on loopback inside the sandbox, with the identity
# headers the sign-in proxy sets. The turn runs detached in the sandbox and is polled (a long openshell sandbox exec
# gets cut). Up to 5 minutes; exit 1 without an answer. Needs the openshell CLI 0.1.7 (scripts/openshell-cli.sh).
set -uo pipefail
OWNER="${1:?usage: $0 <owner> \"<message>\"}"; MSG="${2:?message}"
. "$(dirname "$0")/openshell-cli.sh"
ID="chat-$(date +%s)-$$"
jq -nc --arg u "$ID" --arg m "$MSG" '{model:"openclaw", user:$u, messages:[{role:"user",content:$m}]}' > "$OS_TMP/$ID.json"
sx() { osh sandbox exec "$OWNER" --workspace "$WS" --no-tty -- "$@" 2>/dev/null | grep -vE '^[0-9][0-9T:.Z-]+ +(WARN|ERROR|INFO|DEBUG) openshell:'; }
osh sandbox upload "$OWNER" --workspace "$WS" "$OS_TMP/$ID.json" "/tmp/$ID.json" >/dev/null 2>&1 || { echo "upload failed"; exit 1; }
sx sh -c "nohup curl -sS -m 280 http://127.0.0.1:18789/v1/chat/completions -H 'x-forwarded-preferred-username: $OWNER' \
  -H 'x-forwarded-proto: https' -H 'x-forwarded-for: 10.0.0.1' -H 'content-type: application/json' \
  -d @/tmp/$ID.json > /tmp/$ID.out 2>&1 &" >/dev/null
for i in $(seq 1 30); do
  sleep 10
  out="$(sx sh -c "[ -s /tmp/$ID.out ] && cat /tmp/$ID.out || echo RUNNING")"
  [ "$out" = RUNNING ] && continue
  sx rm -f "/tmp/$ID.json" "/tmp/$ID.out" >/dev/null
  printf '%s\n' "$out" | jq -er '.choices[0].message.content' 2>/dev/null || { printf '%s\n' "$out"; exit 1; }
  exit 0
done
echo "no answer after 5 min"; exit 1
