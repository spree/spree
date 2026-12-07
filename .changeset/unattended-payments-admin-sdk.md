---
"@spree/admin-sdk": minor
---

`PaymentMethod` gains `unattended_payments_supported`: whether the method can charge a saved payment source with no buyer present. `client.orders.payments.create(orderId, { source_id })` is now refused with a `422` for a payment method that needs a source and reports `false`. `Payment` gains `can_authorize`, and `client.orders.payments.authorize(orderId, id)` authorizes a payment on its saved card that was never authorized. `can_capture` is now also true for a failed payment that can be captured again.
