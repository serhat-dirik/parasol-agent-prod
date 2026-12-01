package com.parasol.mcp.mail;

import java.util.Set;

import org.jboss.logging.Logger;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;

import io.vertx.ext.web.Router;
import io.vertx.ext.web.RoutingContext;
import io.vertx.ext.web.handler.BodyHandler;
import jakarta.enterprise.event.Observes;
import jakarta.inject.Inject;
import jakarta.inject.Singleton;

/**
 * HTTP 401 on the MCP endpoint for every call without a valid token. Only discovery stays open: the POSTed messages
 * initialize, initialized, tools/list and ping, and GET (the server-to-client event stream, which carries no mail:
 * results only answer a POSTed call). The gateway's broker and the tool scanner list the tools without a user.
 * Anything else, including any tools/call, a batch, a DELETE or a body that does not parse, needs the token.
 */
@Singleton
public class TokenGate {

    private static final Logger LOG = Logger.getLogger(TokenGate.class);
    private static final ObjectMapper JSON = new ObjectMapper();
    static final Set<String> OPEN = Set.of("initialize", "notifications/initialized", "tools/list", "ping");

    @Inject
    MailAccess access;

    void routes(@Observes Router router) {
        router.routeWithRegex("/mcp(/.*)?").order(-100).handler(BodyHandler.create().setBodyLimit(1_000_000))
                .blockingHandler(this::check);
    }

    static boolean needsToken(String httpMethod, String body) {
        if ("GET".equals(httpMethod)) {
            return false;
        }
        if (!"POST".equals(httpMethod)) {
            return true;
        }
        try {
            JsonNode n = JSON.readTree(body);
            return !(n != null && n.isObject() && OPEN.contains(n.path("method").asText()));
        } catch (Exception e) {
            return true;
        }
    }

    /** The JSON-RPC method(s) of a body, for the refusal log line. */
    static String rpc(String body) {
        try {
            JsonNode n = JSON.readTree(body);
            if (n != null && n.isArray()) {
                StringBuilder b = new StringBuilder("batch");
                n.forEach(m -> b.append(':').append(m.path("method").asText("-")));
                return b.toString();
            }
            return n == null ? "-" : n.path("method").asText("-");
        } catch (Exception e) {
            return "-";
        }
    }

    void check(RoutingContext ctx) {
        String body = ctx.body() == null ? null : ctx.body().asString();
        if (!needsToken(ctx.request().method().name(), body)) {
            ctx.next();
            return;
        }
        try {
            access.verify(ctx.request().getHeader("Authorization"));
            ctx.next();
        } catch (MailAccess.Denied d) {
            LOG.infof("MAIL 401 %s %s rpc=%s reason=%s", ctx.request().method().name(), ctx.request().path(), rpc(body),
                    d.getMessage());
            ctx.response().setStatusCode(401).putHeader("Content-Type", "application/json")
                    .end("{\"error\": \"Unauthorized\", \"message\": \"parasol-mail: " + d.getMessage().replace("\"", "'") + "\"}");
        }
    }
}
