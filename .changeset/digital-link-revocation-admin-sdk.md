---
"@spree/admin-sdk": minor
---

Added `client.digitalLinks.revoke(id)` and `client.digitalLinks.restore(id)`, which take a customer's download access away and give it back. `DigitalLink` gains `revoked` and `revoked_at`.
