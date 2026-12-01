package com.parasol.mcp.claims;

import jakarta.transaction.Transactional;

/** Test helper: how many documents flags (or other demo events) a claim has in this session. */
final class PayoutServiceTestAccess {
    private PayoutServiceTestAccess() {
    }

    @Transactional
    static long flags(String claim) {
        return events(claim, PayoutService.DOCUMENTS_FLAGGED);
    }

    /** How many events of this type a claim has in this session. */
    @Transactional
    static long events(String claim, String type) {
        return ClaimEvent.count("claimNumber = ?1 and eventType = ?2 and id >= ?3", claim, type, PayoutService.DEMO_EVENT_ID_BASE);
    }
}
