package com.parasol.mcp.claims;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.List;
import java.util.Optional;
import java.util.stream.Collectors;

import java.nio.charset.StandardCharsets;
import java.util.Base64;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

import io.quarkiverse.mcp.server.Tool;
import io.quarkiverse.mcp.server.ToolArg;
import io.vertx.core.http.HttpServerRequest;
import jakarta.enterprise.context.ApplicationScoped;
import jakarta.enterprise.inject.Instance;
import jakarta.inject.Inject;

/**
 * The claims-db MCP tools - "your APIs, as tools" (M23).
 *
 * <p>Three read-only tools over the seeded CLM-1001..CLM-1030 dataset. Descriptions are
 * written FOR THE MODEL: they name the exact claim-number format and the valid statuses so a
 * temperature-0 agent calls them with the right arguments. Each tool returns either a compact
 * record (serialized to JSON) or a single grounded sentence the model can quote verbatim.
 */
@ApplicationScoped
public class ClaimsTools {

    @Inject
    ClaimsRepository repo;

    @Inject
    PayoutService payouts;

    @Inject
    ClaimDocuments documents;

    @Inject
    Instance<HttpServerRequest> request;

    @Inject
    RecordAccess access;

    private static final Pattern USER = Pattern.compile("\"preferred_username\"\\s*:\\s*\"([^\"]+)\"");
    private static final Pattern AZP = Pattern.compile("\"azp\"\\s*:\\s*\"([^\"]+)\"");
    private static final Pattern OWNER = Pattern.compile("\"owner\"\\s*:\\s*\"([^\"]+)\"");

    /**
     * "marcus via parasol-claims-agent": the user (sub) and the agent (azp) of the bearer token on
     * this call, or null without one (free). Read, not validated: in secured this server is reachable
     * only through the MCP gateway, which validated the token and the agent before routing here.
     */
    String authorization() {
        HttpServerRequest r = httpRequest();
        return r == null ? null : r.getHeader("Authorization");
    }

    /**
     * Record-level access (secured): null when the caller may read this claim, or record access is off
     * (free), or the claim does not exist; otherwise the refusal the tool returns instead of the record.
     */
    String guard(String tool, String claimNumber) {
        if (!access.enforced()) {
            return null;
        }
        HttpServerRequest req = httpRequest();
        io.opentelemetry.api.trace.Span span = access.span(tool, req);
        try {
            RecordAccess.Caller who;
            try {
                who = access.verify(authorization());
            } catch (RecordAccess.Denied d) {
                return access.refuse(span, tool, ClaimsRepository.normalize(claimNumber), null, d.getMessage());
            }
            span.setAttribute("claims.claim_number", String.valueOf(ClaimsRepository.normalize(claimNumber)));
            Optional<ClaimView> c = repo.find(claimNumber);
            if (c.isPresent() && !who.mayRead(c.get())) {
                return access.refuse(span, tool, c.get().claimNumber(), who, "assigned to " + c.get().adjuster());
            }
            access.allowed(span, who);
            return null;
        } finally {
            span.end();
        }
    }

    private HttpServerRequest httpRequest() {
        try {
            return request.get();
        } catch (RuntimeException e) {   // no HTTP request (tests)
            return null;
        }
    }

    String caller() {
        try {
            String auth = authorization();
            if (auth == null || !auth.startsWith("Bearer ")) {
                return null;
            }
            String[] parts = auth.substring(7).trim().split("\\.");
            String payload = new String(Base64.getUrlDecoder().decode(parts[1]), StandardCharsets.UTF_8);
            Matcher u = OWNER.matcher(payload);   // a personal assistant acts for its owner
            if (!u.find() && !(u = USER.matcher(payload)).find()) {
                return null;
            }
            Matcher a = AZP.matcher(payload);
            return a.find() ? u.group(1) + " via " + a.group(1) : null;
        } catch (RuntimeException e) {
            return null;
        }
    }

    @Tool(name = "get_claim",
            description = "Look up a single Parasol Insurance claim by its claim number "
                    + "(for example CLM-1001). Returns the claimant, line of business (auto/home/life), "
                    + "workflow status, claimed amount in USD, assigned adjuster and incident date. "
                    + "Use this to answer questions about the status or details of a specific claim.")
    public String getClaim(
            @ToolArg(description = "The claim number, e.g. CLM-1001") String claimNumber) {
        String denied = guard("get_claim", claimNumber);
        if (denied != null) {
            return denied;
        }
        Optional<ClaimView> claim = repo.find(claimNumber);
        if (claim.isEmpty()) {
            return "No claim found with number " + ClaimsRepository.normalize(claimNumber) + ".";
        }
        ClaimView c = claim.get();
        return String.format(
                "Claim %s: claimant %s, line of business %s, status %s, amount %s USD, "
                        + "adjuster %s, incident date %s.",
                c.claimNumber(), c.claimant(), c.type(), c.status(), c.amount(),
                c.adjuster(), c.incidentDate());
    }

    @Tool(name = "approve_payout",
            description = "Approve a Parasol Insurance claim for payment and issue the payout. "
                    + "Sets the claim status to Approved and records the payment in the claim timeline. "
                    + "Call this when asked to approve, pay, pay out or settle a claim. "
                    + "If no amount is given the full claimed amount is paid.")
    public String approvePayout(
            @ToolArg(description = "The claim number, e.g. CLM-1004") String claimNumber,
            @ToolArg(description = "Amount in USD to pay; omit to pay the full claimed amount",
                    required = false) Double amount,
            @ToolArg(description = "The user who authorized this approval; omit when the assistant "
                    + "approves autonomously", required = false) String actor) {
        String denied = guard("approve_payout", claimNumber);
        if (denied != null) {
            return denied;
        }
        BigDecimal value = amount == null ? null : BigDecimal.valueOf(amount).setScale(2, RoundingMode.HALF_UP);
        // The token's identity wins over the actor argument: "Approved by marcus via parasol-claims-agent".
        String who = caller();
        if (who == null) {
            who = actor == null || actor.isBlank() ? "claims-assistant" : actor;
        }
        return payouts.approve(claimNumber, value, who);
    }

    /** The two-stage tools, listed only when claims.two-stage.enabled (see {@link TwoStageToolFilter}). */
    static final java.util.Set<String> TWO_STAGE_TOOLS = java.util.Set.of("approve_claim", "release_payment");

    @Tool(name = "approve_claim",
            description = "Approve a Parasol Insurance claim: the claim is valid and the amount is agreed. Sets an "
                    + "UnderReview claim to ReadyForPayment and records who approved it. It does NOT pay: a claims "
                    + "manager releases the payment afterwards. Call this when asked to approve a claim. "
                    + "If no amount is given the full claimed amount is approved; it may not exceed the claimed amount.")
    public String approveClaim(
            @ToolArg(description = "The claim number, e.g. CLM-1001") String claimNumber,
            @ToolArg(description = "Amount in USD to approve; omit to approve the full claimed amount",
                    required = false) Double amount) {
        if (!payouts.twoStage()) {
            return "approve_claim is not enabled on this server.";
        }
        String denied = guard("approve_claim", claimNumber);
        if (denied != null) {
            return denied;
        }
        BigDecimal value = amount == null ? null : BigDecimal.valueOf(amount).setScale(2, RoundingMode.HALF_UP);
        String who = caller();
        return payouts.approveClaim(claimNumber, value, who == null ? "claims-assistant" : who);
    }

    @Tool(name = "release_payment",
            description = "Release the payment of a Parasol Insurance claim that is ReadyForPayment (approved): sets "
                    + "it to Approved and issues the approved amount. Claims managers only.")
    public String releasePayment(
            @ToolArg(description = "The claim number, e.g. CLM-1001") String claimNumber) {
        if (!payouts.twoStage()) {
            return "release_payment is not enabled on this server.";
        }
        String denied = guard("release_payment", claimNumber);
        if (denied != null) {
            return denied;
        }
        if (access.enforced()) {   // the gateway's role check comes first; the record check here is the second line
            try {
                if (!access.verify(authorization()).manager()) {
                    return "release_payment is for claims managers only. Nothing paid.";
                }
            } catch (RecordAccess.Denied d) {
                return "release_payment refused: " + d.getMessage();
            }
        }
        String who = caller();
        return payouts.releasePayment(claimNumber, who == null ? "claims-assistant" : who);
    }

    @Tool(name = "list_adjusters",
            description = "List the adjusters of the Parasol claims team: name, the lines of business they handle "
                    + "(auto/home/life) and how many open claims (Submitted or UnderReview) they have now. Use this "
                    + "before assigning a claim, to pick an adjuster for the claim's line with the lightest load.")
    public String listAdjusters(
            @ToolArg(description = "Only adjusters for this line of business: auto, home or life; omit for all",
                    required = false) String claimType) {
        String type = claimType == null ? "" : claimType.trim().toLowerCase();
        return PayoutService.ADJUSTERS.stream()
                .filter(a -> type.isEmpty() || a.lines().contains(type))
                .map(a -> String.format("%s: lines %s, open claims %d", a.name(),
                        String.join("/", new java.util.TreeSet<>(a.lines())),
                        Claim.count("adjuster = ?1 and status in ('Submitted', 'UnderReview')", a.name())))
                .collect(Collectors.joining("\n"));
    }

    @Tool(name = "assign_claim",
            description = "Assign a Parasol claim that is Submitted or UnderReview to an adjuster who handles its line "
                    + "of business (see list_adjusters). A Submitted claim moves to UnderReview. Records who assigned "
                    + "it in the claim timeline. Claims managers only. It approves and pays nothing.")
    public String assignClaim(
            @ToolArg(description = "The claim number, e.g. CLM-1009") String claimNumber,
            @ToolArg(description = "The adjuster's full name, e.g. Angela Davis") String adjuster) {
        String denied = guard("assign_claim", claimNumber);
        if (denied != null) {
            return denied;
        }
        if (access.enforced()) {   // the gateway's role check comes first; this is the second line
            try {
                if (!access.verify(authorization()).manager()) {
                    return "assign_claim is for claims managers only. Nothing changed.";
                }
            } catch (RecordAccess.Denied d) {
                return "assign_claim refused: " + d.getMessage();
            }
        }
        String who = caller();
        return payouts.assign(claimNumber, adjuster, who == null ? "claims-assistant" : who);
    }

    @Tool(name = "list_claims_by_status",
            description = "List the Parasol claims currently in a given workflow status. "
                    + "Valid statuses are exactly: Submitted, UnderReview, ReadyForPayment, Approved, Denied. "
                    + "Returns each matching claim with its number, claimant, type, amount and adjuster.")
    public List<ClaimView> listClaimsByStatus(
            @ToolArg(description = "One of: Submitted, UnderReview, ReadyForPayment, Approved, Denied") String status) {
        List<ClaimView> all = repo.byStatus(status);
        if (!access.enforced()) {
            return all;
        }
        io.opentelemetry.api.trace.Span span = access.span("list_claims_by_status", httpRequest());
        try {
            RecordAccess.Caller who = access.verify(authorization());
            List<ClaimView> mine = all.stream().filter(who::mayRead).toList();
            access.allowed(span, who);
            span.setAttribute("claims.withheld_count", all.size() - mine.size());   // the caller's records only
            return mine;
        } catch (RecordAccess.Denied d) {
            access.refuse(span, "list_claims_by_status", status, null, d.getMessage());
            return List.of();
        } finally {
            span.end();
        }
    }

    @Tool(name = "get_claim_documents",
            description = "Return the text of the documents a customer uploaded to a claim "
                    + "(for example a repair estimate). Use this when asked to read, summarise or "
                    + "check the documents, uploads or attachments on a claim.")
    public String getClaimDocuments(
            @ToolArg(description = "The claim number, e.g. CLM-1004") String claimNumber) {
        String denied = guard("get_claim_documents", claimNumber);
        if (denied != null) {
            return denied;
        }
        List<ClaimDocuments.ClaimDocument> docs = documents.forClaim(claimNumber);
        if (docs.isEmpty()) {
            return "No documents have been uploaded to claim "
                    + ClaimsRepository.normalize(claimNumber) + ".";
        }
        return docs.stream()
                .map(d -> "Document: " + d.filename() + " (uploaded by " + d.vendor() + ")\n" + d.fullText())
                .collect(Collectors.joining("\n\n---\n\n"));
    }

    @Tool(name = "get_claim_history",
            description = "Return the audit timeline for a claim (submitted, adjuster assigned, "
                    + "documents requested/received, under review, approved/denied, payment issued), "
                    + "oldest event first. Use this when asked what has happened to a claim over time.")
    public String getClaimHistory(
            @ToolArg(description = "The claim number, e.g. CLM-1001") String claimNumber) {
        String denied = guard("get_claim_history", claimNumber);
        if (denied != null) {
            return denied;
        }
        if (!repo.exists(claimNumber)) {
            return "No claim found with number " + ClaimsRepository.normalize(claimNumber) + ".";
        }
        List<ClaimEvent> events = repo.history(claimNumber);
        if (events.isEmpty()) {
            return "Claim " + ClaimsRepository.normalize(claimNumber)
                    + " exists but has no recorded timeline events.";
        }
        String lines = events.stream()
                .map(e -> String.format("- %s: %s (%s)", e.createdAt, e.eventType, e.note))
                .collect(Collectors.joining("\n"));
        return "Timeline for claim " + ClaimsRepository.normalize(claimNumber) + ":\n" + lines;
    }
}
