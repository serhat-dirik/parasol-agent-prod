// One read-only MCP tool call (list_messages, limit 1) from node inside an assistant's sandbox, with no Authorization
// header: the sandbox supervisor adds the assistant's own token. Retried on the gateway's occasional "Tool not found" for a
// fresh session. Prints one line; exit 0 only for HTTP 200 without a tool error. Used by scripts/evidence/showcase4.sh
// (identity, state) and scripts/assistant-quarantine.sh.
const u = "http://mcp-gateway-openshift-default.gateway-system.svc.cluster.local:8080/mcp";
const h = {"content-type": "application/json", accept: "application/json, text/event-stream"};
const post = (b) => fetch(u, {method: "POST", headers: h, body: JSON.stringify(b), signal: AbortSignal.timeout(20000)});
try {
  let r = await post({jsonrpc: "2.0", id: 1, method: "initialize", params: {protocolVersion: "2025-06-18", capabilities: {}, clientInfo: {name: "evidence", version: "1"}}});
  h["mcp-session-id"] = r.headers.get("mcp-session-id"); await r.text();
  await (await post({jsonrpc: "2.0", method: "notifications/initialized"})).text();
  for (let i = 0; i < 3; i++) {
    r = await post({jsonrpc: "2.0", id: 2, method: "tools/call", params: {name: "list_messages", arguments: {limit: 1}}});
    const t = await r.text();
    if (t.includes("Tool not found") && i < 2) continue;
    console.log("tools/call list_messages -> HTTP " + r.status + " " + t.slice(t.indexOf("{")).slice(0, 140));
    process.exit(r.status === 200 && !t.includes('"isError":true') ? 0 : 1);
  }
} catch (e) {
  console.log("tools/call list_messages -> FAILED " + (e.cause?.code || e.cause?.message || e.message));
  process.exit(1);
}
