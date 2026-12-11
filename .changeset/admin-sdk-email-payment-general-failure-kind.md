---
"@spree/admin-sdk": patch
---

`EmailPayment`, the payment data customer email templates render with, gains `general_failure_kind`: why a failed payment failed, such as `incorrect_details`. A payment refused as suspected fraud reads `declined`. It is `null` when the payment is not failed or no reason was recorded.
