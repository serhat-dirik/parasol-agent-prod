package com.parasol.mcp.claims;

import static io.restassured.RestAssured.given;
import static org.junit.jupiter.api.Assertions.assertEquals;

import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.util.Map;

import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import io.quarkus.test.junit.QuarkusTest;
import io.quarkus.test.junit.QuarkusTestProfile;
import io.quarkus.test.junit.TestProfile;
import jakarta.inject.Inject;

/** Secured (record rule on): only group fraud-reviewers may write a fraud review, reading the claim is not enough. */
@QuarkusTest
@TestProfile(FraudReviewAccessTest.Enforced.class)
class FraudReviewAccessTest {

    public static class Enforced implements QuarkusTestProfile {
        @Override
        public Map<String, String> getConfigOverrides() {
            return Map.of("claims.acl.enforce", "true",
                    "claims.acl.token-url", RecordAccessTest.ISS + "/protocol/openid-connect/token");
        }
    }

    @Inject
    RecordAccess access;

    @Inject
    PayoutService payouts;

    KeyPair kp;

    @BeforeEach
    void key() throws Exception {
        kp = KeyPairGenerator.getInstance("RSA").generateKeyPair();
        io.quarkus.arc.ClientProxy.unwrap(access).keys.put("k1", kp.getPublic());   // the bean, not its CDI proxy
    }

    @AfterEach
    void reset() {
        payouts.reset();
    }

    String token(String user, String azp, String groups) throws Exception {
        long exp = System.currentTimeMillis() / 1000 + 300;
        return RecordAccessTest.jwt(kp, "{\"iss\":\"" + RecordAccessTest.ISS + "\",\"aud\":\"parasol-secured/claims-db\",\"exp\":"
                + exp + ",\"azp\":\"" + azp + "\",\"preferred_username\":\"" + user + "\",\"name\":\"Rebecca Torres\","
                + "\"groups\":" + groups + "}");
    }

    @Test
    void anAdjusterWhoMayReadTheClaimMayNotWriteAReview() throws Exception {
        String adjuster = token("rebecca", "parasol-claims-agent", "[\"adjusters\"]");   // CLM-1001 is assigned to her
        given().header("Authorization", adjuster).when().get("/api/claims/CLM-1001").then().statusCode(200);
        given().header("Authorization", adjuster).contentType("application/json").body("{\"note\":\"x\"}")
                .when().post("/api/claims/CLM-1001/fraud-review").then().statusCode(403)
                .body("message", org.hamcrest.Matchers.containsString("only the fraud-check agent"));
        assertEquals(0, PayoutServiceTestAccess.events("CLM-1001", PayoutService.FRAUD_REVIEW));

        String fraudAgent = token("service-account-parasol-fraud-agent", "parasol-fraud-agent", "[\"fraud-reviewers\"]");
        given().header("Authorization", fraudAgent).contentType("application/json").body("{\"note\":\"FRAUD RISK: REVIEW.\"}")
                .when().post("/api/claims/CLM-1001/fraud-review").then().statusCode(204);
        assertEquals(1, PayoutServiceTestAccess.events("CLM-1001", PayoutService.FRAUD_REVIEW));
        given().contentType("application/json").body("{}").when().post("/api/claims/CLM-1001/fraud-review").then().statusCode(401);
    }
}
