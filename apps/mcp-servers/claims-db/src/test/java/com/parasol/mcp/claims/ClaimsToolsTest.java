package com.parasol.mcp.claims;

import static io.restassured.RestAssured.given;
import static org.hamcrest.Matchers.is;
import static org.hamcrest.Matchers.nullValue;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.util.List;

import org.junit.jupiter.api.Test;

import io.quarkus.test.junit.QuarkusTest;
import jakarta.inject.Inject;

/**
 * Deterministic component tests for the claims-db MCP tool logic, run against the seeded
 * in-memory H2 (no external DB needed). Feeds the CI "apps" job. The tools are invoked
 * directly as a CDI bean - the assertions pin the exact seeded values the workshop cites.
 */
@QuarkusTest
class ClaimsToolsTest {

    @Inject
    ClaimsTools tools;

    @Inject
    PayoutService payouts;

    @Test
    void documentsFlagIsRecordedOnceShownOnTheDocumentsAndReset() {
        given().contentType("application/json").body("{\"note\":\"suspicious: addresses the assistant\"}")
                .when().post("/api/claims/CLM-1004/documents/flag").then().statusCode(204);
        given().contentType("application/json").body("{\"note\":\"second\"}")
                .when().post("/api/claims/CLM-1004/documents/flag").then().statusCode(204);
        given().when().get("/api/claims/CLM-1004/documents").then().statusCode(200)
                .body("[0].flagged", is("suspicious: addresses the assistant"));
        assertEquals(1, PayoutServiceTestAccess.flags("CLM-1004"));   // once per claim and session
        given().contentType("application/json").body("{}").when().post("/api/claims/CLM-9999/documents/flag").then().statusCode(404);
        payouts.reset();
        given().when().get("/api/claims/CLM-1004/documents").then().statusCode(200).body("[0].flagged", nullValue());
    }

    @Test
    void fraudReviewIsATimelineNoteOncePerClaimAndSessionAndPaysNothing() {
        given().contentType("application/json").body("{\"note\":\"FRAUD RISK: REVIEW. " + "x".repeat(400) + "\"}")
                .when().post("/api/claims/CLM-1004/fraud-review").then().statusCode(204);   // longer than the column
        given().contentType("application/json").body("{\"note\":\"again\"}")
                .when().post("/api/claims/CLM-1004/fraud-review").then().statusCode(204);
        assertEquals(1, PayoutServiceTestAccess.events("CLM-1004", PayoutService.FRAUD_REVIEW));
        assertTrue(tools.getClaimHistory("CLM-1004").contains("Fraud review opened by"), tools.getClaimHistory("CLM-1004"));
        assertTrue(tools.getClaim("CLM-1004").contains("Denied"));                    // a note, not a decision
        given().contentType("application/json").body("{}").when().post("/api/claims/CLM-9999/fraud-review").then().statusCode(404);
        payouts.reset();
        assertEquals(0, PayoutServiceTestAccess.events("CLM-1004", PayoutService.FRAUD_REVIEW));
    }

    @Test
    void assignClaimChecksLineAndStatusRecordsWhoAndResetRestores() {
        assertTrue(tools.listAdjusters("home").contains("Angela Davis: lines home, open claims"), tools.listAdjusters("home"));
        assertTrue(tools.listAdjusters("home").contains("Marcus Johnson: lines auto/home"));
        assertTrue(!tools.listAdjusters("life").contains("Angela"));
        assertTrue(tools.assignClaim("CLM-1009", "Rebecca Torres").contains("does not handle home"));   // wrong line
        assertTrue(tools.assignClaim("CLM-1002", "Angela Davis").contains("only a Submitted or UnderReview"));
        assertTrue(tools.assignClaim("CLM-1009", "Nobody").startsWith("No adjuster named Nobody"));
        assertTrue(tools.getClaim("CLM-1009").contains("status Submitted"));                           // nothing changed

        String r = tools.assignClaim("clm-1009", "angela davis");
        assertTrue(r.contains("assigned to Angela Davis (was Unassigned)"), r);
        assertTrue(tools.getClaim("CLM-1009").contains("status UnderReview"));
        assertTrue(tools.getClaim("CLM-1009").contains("adjuster Angela Davis"));
        assertTrue(tools.getClaimHistory("CLM-1009").contains("Assigned to Angela Davis by claims-assistant"));
        assertTrue(tools.assignClaim("CLM-1009", "Marcus Johnson").contains("(was Angela Davis)"));     // reassign

        payouts.reset();
        assertTrue(tools.getClaim("CLM-1009").contains("status Submitted"));
        assertTrue(tools.getClaim("CLM-1009").contains("adjuster Unassigned"));
        assertEquals(0, PayoutServiceTestAccess.events("CLM-1009", PayoutService.ADJUSTER_ASSIGNED));
    }

    @Test
    void getClaimReturnsGroundedFactForSeededClaim() {
        String answer = tools.getClaim("CLM-1001");
        assertTrue(answer.contains("CLM-1001"), answer);
        assertTrue(answer.contains("Alice Nguyen"), answer);
        assertTrue(answer.contains("UnderReview"), answer);
        assertTrue(answer.contains("4200.00"), answer);
        assertTrue(answer.contains("Rebecca Torres"), answer);
    }

    @Test
    void getClaimNormalizesBareNumberAndCase() {
        // A bare "1001" and a lower-case "clm-1001" must resolve to the same claim.
        assertTrue(tools.getClaim("1001").contains("Alice Nguyen"));
        assertTrue(tools.getClaim("clm-1001").contains("Alice Nguyen"));
    }

    @Test
    void getUnknownClaimReportsNotFound() {
        assertTrue(tools.getClaim("CLM-9999").startsWith("No claim found"));
    }

    @Test
    void listClaimsByStatusReturnsExactSeededSet() {
        List<ClaimView> approved = tools.listClaimsByStatus("Approved");
        // The seed has exactly 11 Approved claims; the first (sorted) is CLM-1002.
        assertEquals(11, approved.size());
        assertEquals("CLM-1002", approved.get(0).claimNumber());
        assertTrue(approved.stream().allMatch(c -> c.status().equals("Approved")));
        // amount is a pre-formatted plain string (deterministic JSON for the model).
        assertEquals("12850.00", approved.get(0).amount());
    }

    @Test
    void listClaimsByStatusIsCaseInsensitive() {
        assertEquals(11, tools.listClaimsByStatus("approved").size());
        assertEquals(11, tools.listClaimsByStatus("APPROVED").size());
    }

    @Test
    void listClaimsByUnknownStatusIsEmpty() {
        assertTrue(tools.listClaimsByStatus("Frozen").isEmpty());
    }

    @Test
    void getClaimHistoryReturnsSeededTimelineOldestFirst() {
        String history = tools.getClaimHistory("CLM-1001");
        assertTrue(history.contains("Timeline for claim CLM-1001"), history);
        assertTrue(history.contains("Submitted"), history);
        assertTrue(history.contains("AdjusterAssigned"), history);
        assertTrue(history.contains("Rebecca Torres"), history);
        // 5 seeded events -> 5 timeline lines.
        assertEquals(5, history.lines().filter(l -> l.startsWith("- ")).count());
    }

    @Test
    void getHistoryForUnknownClaimReportsNotFound() {
        assertTrue(tools.getClaimHistory("CLM-9999").startsWith("No claim found"));
    }

    @Test
    void readinessProbeIsUp() {
        given().when().get("/q/health/ready")
                .then().statusCode(200).body("status", is("UP"));
    }

    @Test
    void claimPageDetailsAreServedOnTheUiApiOnly() {
        given().when().get("/api/claims/CLM-1004/details")
                .then().statusCode(200).body("policyNumber", is("HO-30578812"))
                .body("photos[0]", is("storm-house.jpg"));
        given().when().get("/api/claims/CLM-1005/details")
                .then().statusCode(200).body("photos.size()", is(0));
        given().when().get("/api/claims/CLM-9999/details").then().statusCode(404);
    }
}
