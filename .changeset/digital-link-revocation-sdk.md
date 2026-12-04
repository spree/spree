---
"@spree/sdk": minor
---

`DigitalLink` gains `revoked`, true when the order was canceled or refunded, or the merchant took access away. A revoked link refuses downloads like an expired one. The webhook event map adds `digital_link.revoked`, `digital_link.restored` and `order.refunded`.
