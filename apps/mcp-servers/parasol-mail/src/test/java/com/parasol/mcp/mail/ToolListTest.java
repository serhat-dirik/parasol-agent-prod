package com.parasol.mcp.mail;

import static com.parasol.mcp.mail.MailMcpTest.post;
import static com.parasol.mcp.mail.MailMcpTest.rpc;
import static com.parasol.mcp.mail.MailMcpTest.session;
import static org.junit.jupiter.api.Assertions.assertEquals;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.regex.Pattern;

import org.junit.jupiter.api.Test;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.SerializationFeature;

import io.quarkus.test.junit.QuarkusTest;

/**
 * The tool definitions the MCP gateway sees on the secured side are the reviewed ones: their sha256 equals the pin
 * parasol.example/tools-sha256 on MCPServerRegistration parasol-mail, read from Git.
 */
@QuarkusTest
class ToolListTest {

    static final Path REGISTRATION = Path.of("../../../gitops/envs/mail/parasol-mail.yaml");
    private static final ObjectMapper SORTED = new ObjectMapper().configure(SerializationFeature.ORDER_MAP_ENTRIES_BY_KEYS, true);

    static JsonNode tools() throws Exception {
        return rpc(post(session(), null, "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/list\"}")).path("result").path("tools");
    }

    static JsonNode tool(JsonNode tools, String name) {
        for (JsonNode t : tools) {
            if (t.path("name").asText().equals(name)) {
                return t;
            }
        }
        throw new AssertionError("no tool " + name + " in " + tools);
    }

    /** The gateway's tool scanner digest (tool-scanner/scan.py digest()): name, description, inputSchema; sorted, compact. */
    static String digest(JsonNode tools) throws Exception {
        List<Map<String, Object>> canon = new ArrayList<>();
        for (JsonNode t : tools) {
            Map<String, Object> m = new LinkedHashMap<>();
            m.put("name", t.path("name").asText());
            m.put("description", t.path("description").asText(""));
            m.put("inputSchema", SORTED.convertValue(t.path("inputSchema"), Map.class));
            canon.add(m);
        }
        canon.sort(Comparator.comparing(m -> (String) m.get("name")));
        byte[] json = SORTED.writeValueAsString(canon).getBytes(StandardCharsets.UTF_8);
        return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(json));
    }

    @Test
    void securedToolDefinitionsMatchTheReviewedPin() throws Exception {
        var m = Pattern.compile("parasol\\.example/tools-sha256: ([0-9a-f]{64})").matcher(Files.readString(REGISTRATION));
        if (!m.find()) {
            throw new AssertionError("no tools-sha256 pin in " + REGISTRATION);
        }
        assertEquals(m.group(1), digest(tools()));
    }
}
