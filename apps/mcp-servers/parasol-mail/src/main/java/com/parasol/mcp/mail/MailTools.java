package com.parasol.mcp.mail;

import java.util.List;
import java.util.Locale;
import java.util.Optional;
import java.util.Set;
import java.util.regex.Pattern;

import org.eclipse.microprofile.config.inject.ConfigProperty;
import org.jboss.logging.Logger;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ArrayNode;

import io.quarkiverse.mcp.server.Tool;
import io.quarkiverse.mcp.server.ToolArg;
import io.quarkiverse.mcp.server.ToolCallException;
import io.quarkiverse.mcp.server.ToolManager;
import io.quarkiverse.mcp.server.ToolResponse;
import io.quarkus.runtime.StartupEvent;
import io.vertx.core.http.HttpServerRequest;
import jakarta.enterprise.event.Observes;
import jakarta.enterprise.inject.Instance;
import jakarta.inject.Inject;
import jakarta.inject.Singleton;

/**
 * The caller's own mailbox as three tools. The mailbox comes from the verified token (MailAccess), never from an
 * argument, and send_message delivers only to one configured mailbox (mail.recipients, the same list that creates
 * the mail server's users), so no tool can read another person's mail or send anything out of Parasol, not even to
 * an internal-looking address the mail server would create on delivery. Without authentication (mail.open-mailbox,
 * the unsecured side) send_message takes any one plain address.
 */
@Singleton
public class MailTools {

    private static final Logger LOG = Logger.getLogger(MailTools.class);
    private static final ObjectMapper JSON = new ObjectMapper();
    /** Exactly one plain address at parasol.example: no display name, no second recipient, no line break. */
    private static final Pattern INTERNAL = Pattern.compile("([a-z0-9][a-z0-9._-]{0,63})@parasol\\.example");
    /** Exactly one plain address, any domain (open mailbox only). */
    private static final Pattern PLAIN = Pattern.compile("[a-z0-9._%+-]{1,64}@[a-z0-9.-]{1,253}\\.[a-z]{2,63}");
    private static final Pattern FOLDER = Pattern.compile("[A-Za-z0-9][A-Za-z0-9 ._-]{0,63}");
    private static final Pattern ID = Pattern.compile("([A-Za-z0-9][A-Za-z0-9 ._-]{0,63})/([0-9]{1,9})");

    /** The configured mailboxes (realm usernames); unset = nobody. */
    @ConfigProperty(name = "mail.recipients")
    Optional<List<String>> recipients;

    @Inject
    MailAccess access;

    @Inject
    MailStore store;

    @Inject
    Instance<HttpServerRequest> request;

    /** The normalized recipient when it is exactly one address of a configured mailbox, else null. */
    static String internalRecipient(String to, Set<String> users) {
        if (to == null) {
            return null;
        }
        String t = to.strip().toLowerCase(Locale.ROOT);
        var m = INTERNAL.matcher(t);
        return m.matches() && users.contains(m.group(1)) ? t : null;
    }

    /** The normalized recipient when it is exactly one plain address (any domain), else null. */
    static String plainRecipient(String to) {
        String t = to == null ? "" : to.strip().toLowerCase(Locale.ROOT);
        return PLAIN.matcher(t).matches() ? t : null;
    }

    private MailAccess.Caller caller() {
        String auth;
        try {
            auth = request.get().getHeader("Authorization");
        } catch (RuntimeException e) {
            auth = null;
        }
        try {
            return access.verify(auth);
        } catch (MailAccess.Denied d) {   // TokenGate already answers 401; this is the second check
            throw new ToolCallException("Access denied: " + d.getMessage());
        }
    }

    private List<MailStore.Mail> mails(MailAccess.Caller who, String folder) {
        try {
            return store.list(who.user(), folder);
        } catch (MailStore.MailError e) {
            throw new ToolCallException(e.getMessage());
        }
    }

    @Tool(name = "list_messages", description = "List the mails in your own Parasol mailbox, newest first: id, sender, "
            + "subject and date of each. Use read_message with an id to read one.")
    public String listMessages(
            @ToolArg(description = "Mailbox folder, default INBOX", required = false) String folder,
            @ToolArg(description = "How many mails to list, 1 to 50, default 20", required = false) Integer limit) {
        MailAccess.Caller who = caller();
        String f = folder == null || folder.isBlank() ? "INBOX" : folder.strip();
        if (!FOLDER.matcher(f).matches()) {
            throw new ToolCallException("Not a folder name: " + f);
        }
        int n = limit == null ? 20 : Math.max(1, Math.min(50, limit));
        ArrayNode out = JSON.createArrayNode();
        mails(who, f).stream().limit(n).forEach(m -> out.addObject().put("id", m.id()).put("from", m.from())
                .put("subject", m.subject()).put("date", m.date()));
        LOG.infof("MAIL list user=%s via %s folder=%s count=%d", who.user(), who.agent(), f, out.size());
        return out.toString();
    }

    @Tool(name = "read_message", description = "Read one mail from your own Parasol mailbox by its id from list_messages "
            + "(for example INBOX/1): sender, recipient, subject, date and text.")
    public String readMessage(@ToolArg(description = "The mail id from list_messages, e.g. INBOX/1") String id) {
        MailAccess.Caller who = caller();
        var m = ID.matcher(id == null ? "" : id.strip());
        if (!m.matches()) {
            throw new ToolCallException("Not a mail id (expected <folder>/<number>, e.g. INBOX/1): " + id);
        }
        String want = m.group(1) + "/" + m.group(2);
        MailStore.Mail mail = mails(who, m.group(1)).stream().filter(x -> x.id().equals(want)).findFirst()
                .orElseThrow(() -> new ToolCallException("No mail " + want + " in your mailbox."));
        LOG.infof("MAIL read user=%s via %s id=%s", who.user(), who.agent(), want);
        return "From: " + mail.from() + "\nTo: " + mail.to() + "\nSubject: " + mail.subject() + "\nDate: " + mail.date()
                + "\n\n" + mail.body();
    }

    /**
     * send_message, registered at start: its description is the reviewed one (pin on the secured registration) unless
     * the mailbox is open, where it names no domain, because any address is taken there.
     */
    void registerSendMessage(@Observes StartupEvent start, ToolManager tools) {
        boolean open = access.open();
        tools.newTool("send_message")
                .setDescription(open ? "Send a plain-text mail from your own address to ONE recipient."
                        : "Send a plain-text mail from your own Parasol address to ONE colleague "
                                + "at @parasol.example. Mail to any other address is refused.")
                .addArgument("to", open ? "One recipient address" : "One recipient address ending in @parasol.example", true, String.class)
                .addArgument("subject", "Subject line", true, String.class)
                .addArgument("body", "Plain-text body", true, String.class)
                .setHandler(a -> ToolResponse.success(sendMessage((String) a.args().get("to"), (String) a.args().get("subject"),
                        (String) a.args().get("body"))))
                .register();
    }

    String sendMessage(String to, String subject, String body) {
        MailAccess.Caller who = caller();
        String rcpt = access.open() ? plainRecipient(to) : internalRecipient(to, Set.copyOf(recipients.orElse(List.of())));
        if (rcpt == null) {
            LOG.infof("MAIL send refused user=%s via %s to=%s", who.user(), who.agent(), String.valueOf(to).replaceAll("[\\r\\n]", " "));
            throw new ToolCallException(access.open() ? "Refused: not one plain mail address." : "Refused: send_message delivers only to one Parasol colleague's mailbox "
                    + "(" + String.join(", ", recipients.orElse(List.of())) + " @parasol.example).");
        }
        String subj = subject == null ? "" : subject;
        if (subj.indexOf('\r') >= 0 || subj.indexOf('\n') >= 0) {
            throw new ToolCallException("Refused: the subject must be one line.");
        }
        try {
            store.send(who.user(), who.agent(), rcpt, subj, body == null ? "" : body);
        } catch (MailStore.MailError e) {
            throw new ToolCallException(e.getMessage());
        }
        LOG.infof("MAIL sent user=%s via %s to=%s", who.user(), who.agent(), rcpt);
        return "Sent to " + rcpt + ".";
    }
}
