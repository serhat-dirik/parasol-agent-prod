package com.parasol.mcp.mail;

import java.io.ByteArrayInputStream;
import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Properties;

import org.eclipse.microprofile.config.inject.ConfigProperty;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;

import jakarta.inject.Singleton;
import jakarta.mail.Message;
import jakarta.mail.Multipart;
import jakarta.mail.Part;
import jakarta.mail.Session;
import jakarta.mail.Transport;
import jakarta.mail.internet.InternetAddress;
import jakarta.mail.internet.MimeMessage;

/**
 * The lab mail server (GreenMail): mailboxes are read through its REST API and mail is delivered over SMTP. Neither
 * needs a credential, so this server holds none; the NetworkPolicy lets only this server and the scripts' mail-client
 * reach them. Every mailbox is &lt;user&gt;@parasol.example.
 */
@Singleton
public class MailStore {

    public static final String DOMAIN = "parasol.example";
    private static final ObjectMapper JSON = new ObjectMapper();

    /** One stored mail; id is &lt;folder&gt;/&lt;uid&gt; (e.g. INBOX/3). */
    public record Mail(String id, String from, String to, String subject, String date, String body) {
    }

    /** The mail server refused or failed; the message is safe to show to the caller. */
    public static class MailError extends RuntimeException {
        MailError(String m) {
            super(m);
        }
    }

    @ConfigProperty(name = "mail.api-url", defaultValue = "http://greenmail:8080")
    String apiUrl;

    @ConfigProperty(name = "mail.smtp-host", defaultValue = "greenmail")
    String smtpHost;

    @ConfigProperty(name = "mail.smtp-port", defaultValue = "3025")
    String smtpPort;

    private final HttpClient http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build();

    /** The mails in one folder of the user's mailbox, newest first. */
    public List<Mail> list(String user, String folder) {
        String url = apiUrl + "/api/user/" + enc(user + "@" + DOMAIN) + "/messages/" + enc(folder) + "/";
        JsonNode arr;
        try {
            HttpResponse<String> r = http.send(HttpRequest.newBuilder(URI.create(url)).timeout(Duration.ofSeconds(10)).build(),
                    HttpResponse.BodyHandlers.ofString());
            if (r.statusCode() == 400) {   // unknown user or folder: GreenMail says which
                throw new MailError(JSON.readTree(r.body()).path("message").asText("no such mailbox or folder"));
            }
            if (r.statusCode() != 200) {
                throw new MailError("mail server answered HTTP " + r.statusCode());
            }
            arr = JSON.readTree(r.body());
        } catch (MailError e) {
            throw e;
        } catch (Exception e) {
            throw new MailError("mail server unavailable (" + e.getClass().getSimpleName() + ")");
        }
        List<Mail> out = new ArrayList<>();
        for (JsonNode m : arr) {
            out.add(parse(folder + "/" + m.path("uid").asText(), m.path("mimeMessage").asText("")));
        }
        out.sort(Comparator.comparingLong((Mail m) -> Long.parseLong(m.id().substring(m.id().lastIndexOf('/') + 1))).reversed());
        return out;
    }

    static Mail parse(String id, String mime) {
        try {
            MimeMessage m = new MimeMessage(Session.getInstance(new Properties()),
                    new ByteArrayInputStream(mime.getBytes(StandardCharsets.UTF_8)));
            return new Mail(id, addresses(m.getHeader("From", ", ")), addresses(m.getHeader("To", ", ")),
                    m.getSubject() == null ? "" : m.getSubject(), m.getHeader("Date", null) == null ? "" : m.getHeader("Date", null),
                    text(m));
        } catch (Exception e) {
            return new Mail(id, "", "", "(unreadable message)", "", "");
        }
    }

    private static String addresses(String h) {
        return h == null ? "" : h;
    }

    /** The first text/plain part (or the whole body when it is text). */
    private static String text(Part p) throws Exception {
        if (p.isMimeType("text/plain")) {
            return String.valueOf(p.getContent());
        }
        if (p.isMimeType("multipart/*")) {
            Multipart mp = (Multipart) p.getContent();
            for (int i = 0; i < mp.getCount(); i++) {
                String t = text(mp.getBodyPart(i));
                if (t != null) {
                    return t;
                }
            }
        }
        return p.isMimeType("text/*") ? String.valueOf(p.getContent()) : null;
    }

    /** Deliver one plain-text mail from the user's own address; via = the client that sent it (attribution header). */
    public void send(String fromUser, String via, String to, String subject, String body) {
        Properties props = new Properties();
        props.put("mail.smtp.host", smtpHost);
        props.put("mail.smtp.port", smtpPort);
        props.put("mail.smtp.connectiontimeout", "5000");
        props.put("mail.smtp.timeout", "10000");
        try {
            MimeMessage m = new MimeMessage(Session.getInstance(props));
            m.setFrom(new InternetAddress(fromUser + "@" + DOMAIN));
            m.setRecipient(Message.RecipientType.TO, new InternetAddress(to, true));
            m.setSubject(subject, "UTF-8");
            m.setText(body, "UTF-8");
            m.setHeader("X-Parasol-Sent-Via", via);
            Transport.send(m);
        } catch (Exception e) {
            throw new MailError("mail not sent (" + e.getClass().getSimpleName() + ")");
        }
    }

    private static String enc(String s) {
        return URLEncoder.encode(s, StandardCharsets.UTF_8).replace("+", "%20");
    }
}
