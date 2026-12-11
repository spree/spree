---
"@spree/sdk": minor
---

`Payment` gains `general_failure_kind`: why a failed payment failed, and so what the customer can do next, such as `incorrect_details`. A payment refused as suspected fraud reads `declined`, except in webhook payloads. It is `null` when the payment is not failed or no reason was recorded.
