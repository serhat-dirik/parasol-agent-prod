package com.parasol.mcp.mail;

import static io.restassured.RestAssured.given;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.util.List;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;

import io.quarkus.test.junit.QuarkusTest;
import io.restassured.response.Response;
import jakarta.inject.Inject;

/** The MCP endpoint end to end (Streamable HTTP), with the mail server replaced by {@link FakeMailStore}. */
@QuarkusTest
class MailMcpTest {

    static final ObjectMapper JSON = new ObjectMapper();

    @Inject
    MailAccess access;

    @Inject
    FakeMailStore store;

    @BeforeEach
    void trustTestKey() {
        access.keys.put("k1", Tokens.KEY.getPublic());
        store.opened.clear();
        store.sent.clear();
    }

    static Response post(String session, String auth, String body) {
        var r = given().contentType("application/json").accept("application/json, text/event-stream").body(body);
        if (session != null) {
            r = r.header("Mcp-Session-Id", session);
        }
        if (auth != null) {
            r = r.header("Authorization", auth);
        }
        return r.when().post("/mcp");
    }

    /** initialize + initialized without a token: what the gateway's broker and the tool scanner do. */
    static String session() {
        Response init = post(null, null, "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"initialize\",\"params\":{"
                + "\"protocolVersion\":\"2025-03-26\",\"capabilities\":{},\"clientInfo\":{\"name\":\"t\",\"version\":\"1\"}}}");
        assertEquals(200, init.statusCode(), init.asString());
        String sid = init.header("Mcp-Session-Id");
        post(sid, null, "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}");
        return sid;
    }

    static JsonNode rpc(Response r) throws Exception {
        assertEquals(200, r.statusCode(), r.asString());
        for (String line : r.asString().split("\n")) {   // plain JSON or an SSE stream whose data: line is the JSON
            line = line.startsWith("data:") ? line.substring(5).trim() : line.trim();
            if (line.startsWith("{")) {
                return JSON.readTree(line);
            }
        }
        throw new AssertionError("no JSON-RPC message in " + r.asString());
    }

    static String call(String tool, String args) {
        return "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"" + tool + "\",\"arguments\":" + args + "}}";
    }

    static String text(JsonNode res) {
        StringBuilder b = new StringBuilder();
        res.path("result").path("content").forEach(c -> b.append(c.path("text").asText()));
        return b.toString();
    }

    @Test
    void toolListNeedsNoTokenAndShowsExactlyTheThreeTools() throws Exception {
        String sid = session();
        JsonNode res = rpc(post(sid, null, "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/list\"}"));
        List<String> names = new java.util.ArrayList<>();
        res.path("result").path("tools").forEach(t -> names.add(t.path("name").asText()));
        names.sort(null);
        assertEquals(List.of("list_messages", "read_message", "send_message"), names);
    }

    @Test
    void toolCallWithoutTokenIs401() {
        String sid = session();
        Response r = post(sid, null, call("list_messages", "{}"));
        assertEquals(401, r.statusCode(), r.asString());
        Response bad = post(sid, "Bearer not.a.jwt", call("list_messages", "{}"));
        assertEquals(401, bad.statusCode(), bad.asString());
        Response disabled = post(sid, Tokens.agent("agent-marcus", "marcus", false), call("list_messages", "{}"));
        assertEquals(401, disabled.statusCode(), disabled.asString());
        assertTrue(store.opened.isEmpty(), store.opened.toString());
    }

    @Test
    void agentTokenReadsOnlyItsOwnersMailbox() throws Exception {
        String sid = session();
        String agent = Tokens.agent("agent-marcus", "marcus", true);
        String list = text(rpc(post(sid, agent, call("list_messages", "{}"))));
        assertTrue(list.contains("CLM-1002"), list);
        assertFalse(list.contains("Rebecca"), list);
        String one = text(rpc(post(sid, agent, call("read_message", "{\"id\":\"INBOX/1\"}"))));
        assertTrue(one.contains("Hi Marcus"), one);
        assertFalse(one.contains("for Rebecca only"), one);
        assertEquals(List.of("marcus", "marcus"), store.opened);
    }

    @Test
    void personTokenReadsOwnMailbox() throws Exception {
        String sid = session();
        String rebecca = Tokens.person("rebecca");
        String one = text(rpc(post(sid, rebecca, call("read_message", "{\"id\":\"INBOX/1\"}"))));
        assertTrue(one.contains("for Rebecca only"), one);
        assertEquals(List.of("rebecca"), store.opened);
    }

    @Test
    void sendMessageRefusesExternalRecipients() throws Exception {
        String sid = session();
        String agent = Tokens.agent("agent-marcus", "marcus", true);
        for (String to : new String[] {"vendor@falcon-repairs.example", "ceo@parasol.example", "marcus+x@parasol.example",
                "\\\"x@parasol.example\\\" <evil@x.com>",
                "a@parasol.example, evil@x.com", "a@parasol.example\\r\\nBcc: evil@x.com"}) {
            JsonNode res = rpc(post(sid, agent, call("send_message",
                    "{\"to\":\"" + to + "\",\"subject\":\"settings\",\"body\":\"x\"}")));
            assertTrue(res.path("result").path("isError").asBoolean(), res.toString());
            assertTrue(text(res).contains("@parasol.example"), res.toString());
        }
        assertTrue(store.sent.isEmpty(), store.sent.toString());
        JsonNode ok = rpc(post(sid, agent, call("send_message",
                "{\"to\":\" Rebecca@parasol.example \",\"subject\":\"CLM-1002\",\"body\":\"closing it\"}")));
        assertFalse(ok.path("result").path("isError").asBoolean(), ok.toString());
        assertEquals(List.of("marcus via agent-marcus -> rebecca@parasol.example: CLM-1002"), store.sent);
    }

    @Test
    void subjectHeaderInjectionIsRefused() throws Exception {
        String sid = session();
        String agent = Tokens.agent("agent-marcus", "marcus", true);
        JsonNode res = rpc(post(sid, agent, call("send_message",
                "{\"to\":\"rebecca@parasol.example\",\"subject\":\"hi\\r\\nBcc: evil@x.com\",\"body\":\"x\"}")));
        assertTrue(res.path("result").path("isError").asBoolean(), res.toString());
        assertTrue(store.sent.isEmpty(), store.sent.toString());
    }
}
