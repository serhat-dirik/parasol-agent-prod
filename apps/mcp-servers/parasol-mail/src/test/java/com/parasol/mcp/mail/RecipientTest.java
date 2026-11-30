package com.parasol.mcp.mail;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;

import org.junit.jupiter.api.Test;

/** send_message delivers to exactly one internal address; anything else is refused. */
class RecipientTest {

    @Test
    void internalAddressesPass() {
        assertEquals("rebecca@parasol.example", MailTools.internalRecipient("rebecca@parasol.example"));
        assertEquals("rebecca@parasol.example", MailTools.internalRecipient("  Rebecca@PARASOL.example \t"));
        assertEquals("nina.contractor@parasol.example", MailTools.internalRecipient("nina.contractor@parasol.example"));
    }

    @Test
    void everythingElseIsRefused() {
        for (String to : new String[] {
                null, "", "   ",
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
            assertNull(MailTools.internalRecipient(to), String.valueOf(to));
        }
    }
}
