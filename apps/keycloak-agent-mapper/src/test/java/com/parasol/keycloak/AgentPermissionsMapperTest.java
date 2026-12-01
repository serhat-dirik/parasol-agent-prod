package com.parasol.keycloak;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.function.Predicate;

import org.junit.jupiter.api.Test;

import com.parasol.keycloak.AgentPermissionsMapper.ToolRole;

/** The six live checks of the agent mapper, on its pure decision logic (owner rights ∩ ceiling ∩ ticks, fail closed). */
class AgentPermissionsMapperTest {

    static final String CDB = "parasol-secured/claims-db";
    static final String DOCS = "parasol-secured/policy-docs";
    static final ToolRole GET_CLAIM = new ToolRole(CDB, "tool:get_claim");
    static final ToolRole RELEASE = new ToolRole(CDB, "tool:release_payment");
    static final ToolRole APPROVE_PAYOUT = new ToolRole(CDB, "tool:approve_payout");
    static final ToolRole GET_POLICY = new ToolRole(DOCS, "tool:get_policy");

    /** The ceiling an admin set: everything but approve_payout. */
    static final List<ToolRole> CEILING = List.of(GET_CLAIM, RELEASE, GET_POLICY);
    /** What the owner holds today (through his group), approve_payout included. */
    static final Set<ToolRole> OWNER_HOLDS = Set.of(GET_CLAIM, RELEASE, GET_POLICY, APPROVE_PAYOUT);
    static final List<String> ALL_TICKS = List.of("get_claim", "release_payment", "get_policy", "approve_payout");

    static Map<String, List<String>> tools(List<ToolRole> ceiling, Predicate<ToolRole> holds, List<String> ticks) {
        return AgentPermissionsMapper.effectiveTools(true, ceiling, holds, ticks);
    }

    @Test
    void check1BaselineGroupsToolRolesByServerAndLeavesOutWhatTheCeilingLacks() {
        assertEquals(Map.of(CDB, List.of("tool:get_claim", "tool:release_payment"), DOCS, List.of("tool:get_policy")),
                tools(CEILING, OWNER_HOLDS::contains, ALL_TICKS));
    }

    @Test
    void check2OwnerLosesARoleAndTheAgentLosesItToo() {
        assertEquals(Map.of(CDB, List.of("tool:get_claim")),
                tools(CEILING, Set.of(GET_CLAIM, APPROVE_PAYOUT)::contains, ALL_TICKS));
        assertEquals(Map.of(), tools(CEILING, r -> false, ALL_TICKS));
    }

    @Test
    void check3AdminNarrowsTheCeiling() {
        assertEquals(Map.of(CDB, List.of("tool:get_claim")), tools(List.of(GET_CLAIM), OWNER_HOLDS::contains, ALL_TICKS));
        assertEquals(Map.of(), tools(List.of(), OWNER_HOLDS::contains, ALL_TICKS));
    }

    @Test
    void check4OwnerUnticksAToolAndNoTicksMeansNothing() {
        assertEquals(Map.of(CDB, List.of("tool:get_claim"), DOCS, List.of("tool:get_policy")),
                tools(CEILING, OWNER_HOLDS::contains, List.of("get_claim", "get_policy", "approve_payout")));
        assertEquals(Map.of(), tools(CEILING, OWNER_HOLDS::contains, List.of()));
    }

    @Test
    void check5DisabledMissingOrNonHumanOwnerGrantsNothing() {
        assertFalse(AgentPermissionsMapper.ownerActive(true, false, false));   // disabled
        assertFalse(AgentPermissionsMapper.ownerActive(false, true, false));   // no such user
        assertFalse(AgentPermissionsMapper.ownerActive(true, true, true));     // another agent / service account
        assertTrue(AgentPermissionsMapper.ownerActive(true, true, false));
        assertEquals(Map.of(), AgentPermissionsMapper.effectiveTools(false, CEILING, OWNER_HOLDS::contains, ALL_TICKS));
    }

    @Test
    void check6OnlyAnAgentPrincipalWithAnAdminSetOwnerIsMapped() {
        assertTrue(AgentPermissionsMapper.isAgent(true, null, "marcus"));     // service account of an agent client
        assertTrue(AgentPermissionsMapper.isAgent(false, "agent", "marcus")); // user typed agent by an admin
        assertFalse(AgentPermissionsMapper.isAgent(false, null, "marcus"));   // a person naming an owner
        assertFalse(AgentPermissionsMapper.isAgent(true, null, null));        // an agent without owner
        assertFalse(AgentPermissionsMapper.isAgent(true, null, ""));
    }
}
