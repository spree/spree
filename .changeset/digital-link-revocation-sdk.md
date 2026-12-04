---
"@spree/sdk": minor
---

`DigitalLink` gains `revoked`, the link's current state: a cancel, a refund or the merchant can revoke a link, and the merchant can restore it. A revoked link refuses downloads like an expired one. The webhook event map adds `digital_link.revoked`, `digital_link.restored` and `order.refunded`.
