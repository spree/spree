---
"@spree/admin-sdk": minor
---

Added `client.digitalLinks.revoke(id)` and `client.digitalLinks.restore(id)`, which revoke a customer's download link and lift the revoke. Restoring leaves the downloads used and the expiry as they were, so a link that expired meanwhile also needs `reset`. `DigitalLink` gains `revoked` and `revoked_at`.
