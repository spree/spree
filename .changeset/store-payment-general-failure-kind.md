---
"@spree/sdk": minor
---

`Payment` gains `general_failure_kind`: why a failed payment failed, and so what the customer can do next, such as `incorrect_details`. A payment refused as suspected fraud reads `declined`. It is `null` when the payment did not fail or no reason was recorded.
