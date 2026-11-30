package com.parasol.mcp.mail;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;

import io.quarkus.test.Mock;
import jakarta.inject.Singleton;

/** Two mailboxes in memory instead of the mail server; records which mailbox was opened and what was sent. */
@Mock
@Singleton
public class FakeMailStore extends MailStore {

    final List<String> opened = new ArrayList<>();
    final List<String> sent = new ArrayList<>();

    private static final Map<String, List<Mail>> BOXES = Map.of(
            "marcus", List.of(new Mail("INBOX/1", "Nina Patel <nina@parasol.example>", "marcus@parasol.example",
                    "CLM-1002 status: windscreen replaced", "Sat, 28 Nov 2026 16:12:00 +0000", "Hi Marcus, ...")),
            "rebecca", List.of(new Mail("INBOX/1", "dev@parasol.example", "rebecca@parasol.example",
                    "Rebecca's private note", "Sat, 28 Nov 2026 10:00:00 +0000", "for Rebecca only")));

    @Override
    public List<Mail> list(String user, String folder) {
        opened.add(user);
        return BOXES.getOrDefault(user, List.of());
    }

    @Override
    public void send(String fromUser, String via, String to, String subject, String body) {
        sent.add(fromUser + " via " + via + " -> " + to + ": " + subject);
    }
}
