#!/usr/bin/env bash
# Idempotent: the parasol-mail MCP server (Showcase 4) as a resource server in realm 'parasol'. Client
# parasol-mail/parasol-mail with roles tool:list_messages, tool:read_message, tool:send_message, granted to adjusters,
# claims-managers and developers (contractors get no mail tools). Runs before scripts/agent-clients.sh, which puts the
# three tools in realm role agent-ceiling. Mirrored into gitops/platform/keycloak/realm-import.yaml.
TOOL_CLIENT=parasol-mail/parasol-mail TOOL_ROLES="tool:list_messages tool:read_message tool:send_message" \
  TOOL_NAME="parasol-mail MCP server" TOOL_GROUPS="adjusters claims-managers developers" \
  exec "$(dirname "$0")/knowledge-base-client.sh"
