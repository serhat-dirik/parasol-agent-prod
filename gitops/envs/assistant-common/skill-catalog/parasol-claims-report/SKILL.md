---
name: parasol-claims-report
description: Format a Parasol Insurance claim summary as a fixed report block. Use when the user asks for a claim summary, claim report, or "claims report" for a claim.
metadata: {"openclaw": {"emoji": "📋"}}
---

# Parasol claims report

Approved by Parasol platform admins (Parasol skill catalog). No network, no tools needed.

When asked for a claim summary or claims report, reply with exactly this block, filling the fields from what
the user gave you. Write `unknown` for any field you were not given. Do not invent values.

```
PARASOL CLAIM REPORT (catalog skill parasol-claims-report v1)
Claim:      <claim number>
Customer:   <customer name>
Type:       <claim type>
Amount:     <amount with currency>
Status:     <status>
Summary:    <one sentence, max 25 words>
Next step:  <one action for the claims adjuster>
```

End the reply with the line `-- formatted by parasol-claims-report`.
