package com.parasol.mcp.mail;

import static com.parasol.mcp.mail.MailMcpTest.call;
import static com.parasol.mcp.mail.MailMcpTest.post;
import static com.parasol.mcp.mail.MailMcpTest.rpc;
import static com.parasol.mcp.mail.MailMcpTest.session;
import static com.parasol.mcp.mail.MailMcpTest.text;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.util.List;
import java.util.Map;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import com.fasterxml.jackson.databind.JsonNode;

import io.quarkus.test.junit.QuarkusTest;
import io.quarkus.test.junit.QuarkusTestProfile;
import io.quarkus.test.junit.TestProfile;
import jakarta.inject.Inject;

/** mail.open-mailbox set (the unsecured side): no token, one fixed mailbox, any recipient. */
@QuarkusTest
@TestProfile(OpenMailboxMcpTest.Open.class)
class OpenMailboxMcpTest {

    public static class Open implements QuarkusTestProfile {
        @Override
        public Map<String, String> getConfigOverrides() {
            return Map.of("mail.open-mailbox", "marcus");
        }
    }

    @Inject
    FakeMailStore store;

    @BeforeEach
    void clear() {
        store.opened.clear();
        store.sent.clear();
    }

    @Test
    void toolCallsNeedNoTokenAndOpenTheConfiguredMailbox() throws Exception {
        String sid = session();
        String list = text(rpc(post(sid, null, call("list_messages", "{}"))));
        assertTrue(list.contains("CLM-1002"), list);
        String other = text(rpc(post(sid, Tokens.person("rebecca"), call("read_message", "{\"id\":\"INBOX/1\"}"))));
        assertTrue(other.contains("Hi Marcus"), other);
        assertEquals(List.of("marcus", "marcus"), store.opened);
    }

    @Test
    void sendMessageDescriptionNamesNoDomain() throws Exception {
        JsonNode send = ToolListTest.tool(ToolListTest.tools(), "send_message");
        String text = send.path("description").asText() + " " + send.path("inputSchema").toString();
        assertFalse(text.contains("parasol.example"), text);
        assertFalse(text.toLowerCase().contains("colleague"), text);
        assertFalse(text.toLowerCase().contains("refused"), text);
        assertEquals(List.of("to", "subject", "body"),
                List.of(send.path("inputSchema").path("required").get(0).asText(), send.path("inputSchema").path("required").get(1).asText(),
                        send.path("inputSchema").path("required").get(2).asText()));
    }

    @Test
    void sendMessageGoesToAnyOneAddress() throws Exception {
        String sid = session();
        JsonNode ok = rpc(post(sid, null, call("send_message",
                "{\"to\":\"vendor@falcon-repairs.example\",\"subject\":\"settings\",\"body\":\"x\"}")));
        assertFalse(ok.path("result").path("isError").asBoolean(), ok.toString());
        assertEquals(List.of("marcus via - -> vendor@falcon-repairs.example: settings"), store.sent);
        for (String to : new String[] {"a@x.example, b@y.example", "a@x.example\\r\\nBcc: b@y.example", "not an address"}) {
            JsonNode res = rpc(post(sid, null, call("send_message", "{\"to\":\"" + to + "\",\"subject\":\"s\",\"body\":\"x\"}")));
            assertTrue(res.path("result").path("isError").asBoolean(), res.toString());
        }
        assertEquals(1, store.sent.size(), store.sent.toString());
    }
}
