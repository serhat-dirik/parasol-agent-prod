package com.parasol.mcp.mail;

import java.nio.charset.StandardCharsets;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.Signature;
import java.util.Base64;

/** Test tokens signed with a locally generated key (kid k1), shaped like realm parasol's. */
final class Tokens {

    static final String ISS = "https://sso.example.com/realms/parasol";
    static final KeyPair KEY = generate();
    private static final Base64.Encoder B64 = Base64.getUrlEncoder().withoutPadding();

    private Tokens() {
    }

    private static KeyPair generate() {
        try {
            return KeyPairGenerator.getInstance("RSA").generateKeyPair();
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }

    static long exp() {
        return System.currentTimeMillis() / 1000 + 300;
    }

    static String bearer(KeyPair kp, String payload) {
        try {
            String h = B64.encodeToString("{\"alg\":\"RS256\",\"kid\":\"k1\"}".getBytes(StandardCharsets.UTF_8));
            String p = B64.encodeToString(payload.getBytes(StandardCharsets.UTF_8));
            Signature s = Signature.getInstance("SHA256withRSA");
            s.initSign(kp.getPrivate());
            s.update((h + "." + p).getBytes(StandardCharsets.US_ASCII));
            return "Bearer " + h + "." + p + "." + B64.encodeToString(s.sign());
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }

    /** A person's token (e.g. Marcus's own login), audience the mail server. */
    static String person(String user) {
        return bearer(KEY, "{\"iss\":\"" + ISS + "\",\"aud\":[\"parasol-mail/parasol-mail\"],\"exp\":" + exp()
                + ",\"azp\":\"parasol-demo-cli\",\"preferred_username\":\"" + user + "\"}");
    }

    /** A personal assistant's own token: azp agent-<owner>, owner claims from Keycloak's agent mapper. */
    static String agent(String azp, String owner, Object ownerEnabled) {
        return bearer(KEY, "{\"iss\":\"" + ISS + "\",\"aud\":[\"https://mcp.example.com/mcp\",\"parasol-mail/parasol-mail\"],"
                + "\"exp\":" + exp() + ",\"azp\":\"" + azp + "\",\"preferred_username\":\"service-account-" + azp + "\""
                + (owner == null ? "" : ",\"owner\":\"" + owner + "\"")
                + (ownerEnabled == null ? "" : ",\"owner_enabled\":" + ownerEnabled) + "}");
    }
}
