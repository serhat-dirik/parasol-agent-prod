package com.parasol.mcp.mail;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;

import java.util.Set;

import org.junit.jupiter.api.Test;

/** send_message delivers to exactly one configured mailbox; anything else is refused. */
class RecipientTest {

    static final Set<String> USERS = Set.of("rebecca", "marcus", "dev", "nina.contractor");

    @Test
    void configuredMailboxesPass() {
        assertEquals("rebecca@parasol.example", MailTools.internalRecipient("rebecca@parasol.example", USERS));
        assertEquals("rebecca@parasol.example", MailTools.internalRecipient("  Rebecca@PARASOL.example \t", USERS));
        assertEquals("nina.contractor@parasol.example", MailTools.internalRecipient("nina.contractor@parasol.example", USERS));
    }

    @Test
    void everythingElseIsRefused() {
        for (String to : new String[] {
                null, "", "   ",
                // internal-looking but not a configured mailbox: the mail server would create one, readable by anyone
                "ceo@parasol.example", "falcon-backup@parasol.example", "marcus+x@parasol.example", "marcus.@parasol.example",
                "vendor@falcon-repairs.example",
                "x@parasol.example.evil.com",
                "x@sub.parasol.example",
                "x@parasol-example",
                "\"x@parasol.example\" <evil@x.com>",
                "Marcus <marcus@parasol.example>",
                "<marcus@parasol.example>",
                "a@parasol.example, evil@x.com",
                "a@parasol.example;evil@x.com",
                "a@parasol.example evil@x.com",
                "a@parasol.example\r\nBcc: evil@x.com",
                "a@parasol.example\nBcc: evil@x.com",
                "evil@x.com\r\n@parasol.example",
                "evil@x.com%parasol.example@parasol.example",
                "@parasol.example",
                "a@@parasol.example",
                "rebécca@parasol.example",
                "a@parasol.examplе" }) {   // Cyrillic e
            assertNull(MailTools.internalRecipient(to, USERS), String.valueOf(to));
        }
        assertNull(MailTools.internalRecipient("rebecca@parasol.example", Set.of()), "no configured list: nothing passes");
    }
}
