---
"@spree/admin-sdk": patch
---

An order's activities include the emails sent to the customer about it, in the new `emails` category, with kinds such as `order.confirmation_sent` and `invoice.sent`. A resend has `resend: true` in its `details`.
