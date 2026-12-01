#!/usr/bin/env bash
# assistant-reset.sh : the Showcase 4 part of scripts/reset.sh. Marcus's two assistants (claims and fraud review: the
# claims-db resets are reset.sh's): both inboxes back to the routine mail, the attacker inbox empty, the secured sandbox
# started if it is Stopped, out of quarantine, its memory and sessions gone, the unsecured one on a new model key and
# restarted (its state lives in the container), and Marcus's agent_tools ticks back to the provisioned set. Each part is
# skipped when its side is not installed. In the Showroom Terminal it runs on the assistant-ops runner.
[ -z "${ASSISTANT_OPS_URL:-}" ] || exec "$(dirname "$0")/assistant-ops.sh" assistant-reset.sh "$@"   # Showroom Terminal: on the assistant-ops runner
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
