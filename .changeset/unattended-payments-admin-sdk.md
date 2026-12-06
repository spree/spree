---
"@spree/admin-sdk": minor
---

`PaymentMethod` gains `unattended_payments_supported`: whether the method can charge a saved payment source with no buyer present. `client.orders.payments.create(orderId, { source_id })` is now refused with a `422` for a payment method that needs a source and reports `false`.
