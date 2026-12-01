package com.parasol.mcp.mail;

import java.math.BigInteger;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.security.KeyFactory;
import java.security.PublicKey;
import java.security.Signature;
import java.security.spec.RSAPublicKeySpec;
import java.time.Duration;
import java.util.Base64;
import java.util.Map;
import java.util.Optional;
import java.util.concurrent.ConcurrentHashMap;
import java.util.regex.Pattern;

import org.eclipse.microprofile.config.inject.ConfigProperty;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;

import jakarta.inject.Singleton;

/**
 * Whose mailbox a call may open, from the bearer token the MCP gateway forwards, verified here against Keycloak's
 * signing keys (signature, expiry, issuer, audience parasol-mail/parasol-mail), the same way claims-db does it.
 * A personal assistant's own token (azp agent-&lt;owner&gt;, Keycloak mapper agent-effective-permissions) opens its
 * owner's mailbox while the owner is enabled; any other token opens the mailbox of its preferred_username.
 * Everything else is refused: no token, a bad token, a disabled or missing owner, an owner the client is not named
 * after, an owner claim on a token that is not a personal assistant's.
 * With mail.open-mailbox set (the unsecured side only) there is no authentication at all: every call, with or without
 * a token, opens that one mailbox. Unset (the default), a valid token is required.
 */
@Singleton
public class MailAccess {

    static final String AUDIENCE = "parasol-mail/parasol-mail";
    private static final ObjectMapper JSON = new ObjectMapper();
    private static final Base64.Decoder B64 = Base64.getUrlDecoder();
    private static final Pattern USER = Pattern.compile("[a-z0-9][a-z0-9._-]{0,63}");

    /** The verified caller: the mailbox user (realm username) and the client that called (azp). */
    public record Caller(String user, String agent) {
    }

    /** No valid caller: the call is refused. */
    public static class Denied extends RuntimeException {
        Denied(String m) {
            super(m);
        }
    }

    /** e.g. https://keycloak.keycloak.svc:8443/realms/parasol/protocol/openid-connect/token: the signing keys come from there. */
    @ConfigProperty(name = "mail.token-url")
    Optional<String> tokenUrl;

    /** The realm's public issuer the tokens carry (https://sso.apps.example.com/realms/parasol); unset: the realm URL. */
    @ConfigProperty(name = "mail.issuer")
    Optional<String> issuer;

    /** No authentication: every caller opens this mailbox. Unset by default (authentication required). */
    @ConfigProperty(name = "mail.open-mailbox")
    Optional<String> openMailbox = Optional.empty();

    boolean open() {
        return openMailbox.filter(m -> !m.isBlank()).isPresent();
    }

    final Map<String, PublicKey> keys = new ConcurrentHashMap<>();   // kid -> key
    private final HttpClient http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5))
            .sslContext(ServiceCa.sslContext()).build();
    private volatile long lastFetch;

    String realmUrl() {
        return tokenUrl.filter(u -> !u.isBlank()).map(u -> u.split("/protocol/")[0])
                .orElseThrow(() -> new Denied("mail.token-url not set"));
    }

    String issuer() {
        return issuer.filter(i -> !i.isBlank()).orElseGet(this::realmUrl);
    }

    public Caller verify(String authorization) {
        if (open()) {
            return new Caller(openMailbox.get().strip(), "-");
        }
        if (authorization == null || !authorization.startsWith("Bearer ")) {
            throw new Denied("no caller token");
        }
        try {
            String[] p = authorization.substring(7).trim().split("\\.");
            if (p.length != 3) {
                throw new Denied("not a signed token");
            }
            JsonNode header = JSON.readTree(B64.decode(p[0]));
            JsonNode claims = JSON.readTree(B64.decode(p[1]));
            if (!"RS256".equals(header.path("alg").asText())) {
                throw new Denied("unsupported token algorithm");
            }
            Signature sig = Signature.getInstance("SHA256withRSA");
            sig.initVerify(key(header.path("kid").asText()));
            sig.update((p[0] + "." + p[1]).getBytes(StandardCharsets.US_ASCII));
            if (!sig.verify(B64.decode(p[2]))) {
                throw new Denied("bad token signature");
            }
            if (claims.path("exp").asLong() * 1000 < System.currentTimeMillis()) {
                throw new Denied("token expired");
            }
            if (!issuer().equals(claims.path("iss").asText())) {
                throw new Denied("token from another issuer");
            }
            JsonNode aud = claims.path("aud");
            boolean audOk = false;
            for (JsonNode a : aud.isArray() ? aud : JSON.createArrayNode().add(aud)) {
                audOk |= AUDIENCE.equals(a.asText());
            }
            if (!audOk) {
                throw new Denied("token not issued for " + AUDIENCE);
            }
            String azp = claims.path("azp").asText("");
            String user;
            if (azp.startsWith("agent-")) {
                JsonNode enabled = claims.path("owner_enabled");
                user = claims.path("owner").asText("");
                if (!enabled.isBoolean() || !enabled.asBoolean() || user.isEmpty()) {
                    throw new Denied("agent owner not enabled");
                }
                if (!azp.equals("agent-" + user)) {
                    throw new Denied("agent " + azp + " is not owned by " + user);
                }
            } else if (claims.has("owner")) {
                throw new Denied("owner claim on a token that is not a personal assistant's");
            } else {
                user = claims.path("preferred_username").asText("");
            }
            if (!USER.matcher(user).matches()) {
                throw new Denied("no mailbox user in the token");
            }
            return new Caller(user, azp.isEmpty() ? "-" : azp);
        } catch (Denied d) {
            throw d;
        } catch (Exception e) {
            throw new Denied("invalid token (" + e.getClass().getSimpleName() + ")");
        }
    }

    /** The realm's signing key by kid; the JWKS is re-read on an unknown kid, at most every 30 s. */
    private PublicKey key(String kid) throws Exception {
        PublicKey k = keys.get(kid);
        if (k == null && System.currentTimeMillis() - lastFetch > 30_000) {
            lastFetch = System.currentTimeMillis();
            HttpResponse<String> r = http.send(HttpRequest.newBuilder(URI.create(realmUrl() + "/protocol/openid-connect/certs"))
                    .timeout(Duration.ofSeconds(10)).build(), HttpResponse.BodyHandlers.ofString());
            for (JsonNode j : JSON.readTree(r.body()).path("keys")) {
                if ("RSA".equals(j.path("kty").asText()) && "sig".equals(j.path("use").asText("sig"))) {
                    keys.put(j.path("kid").asText(), KeyFactory.getInstance("RSA").generatePublic(new RSAPublicKeySpec(
                            new BigInteger(1, B64.decode(j.path("n").asText())), new BigInteger(1, B64.decode(j.path("e").asText())))));
                }
            }
            k = keys.get(kid);
        }
        if (k == null) {
            throw new Denied("unknown signing key");
        }
        return k;
    }
}
