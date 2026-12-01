package com.parasol.mcp.mail;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;

import java.security.KeyPairGenerator;
import java.util.Optional;

import org.junit.jupiter.api.Test;

/** Plain JUnit: whose mailbox a token opens, and every way a token is refused. */
class MailAccessTest {

    static MailAccess access() {
        MailAccess a = new MailAccess();
        a.tokenUrl = Optional.of("https://keycloak.keycloak.svc:8443/realms/parasol/protocol/openid-connect/token");
        a.issuer = Optional.of(Tokens.ISS);
        a.keys.put("k1", Tokens.KEY.getPublic());
        return a;
    }

    @Test
    void authenticationIsRequiredByDefault() {
        MailAccess a = access();
        assertEquals(Optional.empty(), a.openMailbox);
        assertThrows(MailAccess.Denied.class, () -> a.verify(null));
    }

    @Test
    void openMailboxNeedsNoTokenAndIsAlwaysTheConfiguredOne() {
        MailAccess a = access();
        a.openMailbox = Optional.of("marcus");
        assertEquals(new MailAccess.Caller("marcus", "-"), a.verify(null));
        assertEquals(new MailAccess.Caller("marcus", "-"), a.verify("Bearer not.a.jwt"));
        assertEquals(new MailAccess.Caller("marcus", "-"), a.verify(Tokens.person("rebecca")));   // a token changes nothing
    }

    @Test
    void agentTokenOpensItsOwnersMailbox() {
        MailAccess.Caller c = access().verify(Tokens.agent("agent-marcus", "marcus", true));
        assertEquals(new MailAccess.Caller("marcus", "agent-marcus"), c);
    }

    @Test
    void personTokenOpensOwnMailbox() {
        assertEquals("rebecca", access().verify(Tokens.person("rebecca")).user());
    }

    @Test
    void agentTokensFailClosed() {
        MailAccess a = access();
        // owner disabled, missing or not a JSON boolean
        assertThrows(MailAccess.Denied.class, () -> a.verify(Tokens.agent("agent-marcus", "marcus", false)));
        assertThrows(MailAccess.Denied.class, () -> a.verify(Tokens.agent("agent-marcus", "marcus", null)));
        assertThrows(MailAccess.Denied.class, () -> a.verify(Tokens.agent("agent-marcus", "marcus", "\"true\"")));
        // an agent client without an owner is nobody's mailbox (not its service-account name)
        assertThrows(MailAccess.Denied.class, () -> a.verify(Tokens.agent("agent-marcus", null, true)));
        // the owner must be the one the client is named after
        assertThrows(MailAccess.Denied.class, () -> a.verify(Tokens.agent("agent-marcus", "rebecca", true)));
        // an owner claim on a token that is not a personal assistant's: refused, never read as that owner
        assertThrows(MailAccess.Denied.class, () -> a.verify(Tokens.agent("parasol-claims-agent", "marcus", true)));
    }

    @Test
    void invalidTokensAreRefused() throws Exception {
        MailAccess a = access();
        assertThrows(MailAccess.Denied.class, () -> a.verify(null));
        assertThrows(MailAccess.Denied.class, () -> a.verify("Basic abc"));
        assertThrows(MailAccess.Denied.class, () -> a.verify("Bearer not.a.jwt"));
        String other = "{\"iss\":\"" + Tokens.ISS + "\",\"aud\":\"parasol-secured/claims-db\",\"exp\":" + Tokens.exp()
                + ",\"azp\":\"x\",\"preferred_username\":\"marcus\"}";
        assertThrows(MailAccess.Denied.class, () -> a.verify(Tokens.bearer(Tokens.KEY, other)));        // audience
        String expired = "{\"iss\":\"" + Tokens.ISS + "\",\"aud\":\"parasol-mail/parasol-mail\",\"exp\":1"
                + ",\"azp\":\"x\",\"preferred_username\":\"marcus\"}";
        assertThrows(MailAccess.Denied.class, () -> a.verify(Tokens.bearer(Tokens.KEY, expired)));
        String foreign = "{\"iss\":\"https://evil.example.com/realms/parasol\",\"aud\":\"parasol-mail/parasol-mail\",\"exp\":"
                + Tokens.exp() + ",\"azp\":\"x\",\"preferred_username\":\"marcus\"}";
        assertThrows(MailAccess.Denied.class, () -> a.verify(Tokens.bearer(Tokens.KEY, foreign)));
        var stranger = KeyPairGenerator.getInstance("RSA").generateKeyPair();                            // signature
        assertThrows(MailAccess.Denied.class, () -> a.verify(Tokens.bearer(stranger, other.replace("parasol-secured/claims-db", "parasol-mail/parasol-mail"))));
        // a user name that is not a plain mailbox name (path or address tricks)
        assertThrows(MailAccess.Denied.class, () -> a.verify(Tokens.person("../rebecca")));
        assertThrows(MailAccess.Denied.class, () -> a.verify(Tokens.person("marcus@evil.example")));
    }
}
