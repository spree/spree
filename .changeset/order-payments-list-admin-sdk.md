---
"@spree/admin-sdk": minor
---

`PaymentSource` carries `type` (what the customer paid with, such as `klarna` or `ideal`) and `display_name`. `CreditCard` carries `wallet_type`, such as `apple_pay`, when the card was paid through a wallet. `Payment` carries `refundable_amount`, what can still be refunded on it. `client.customers.paymentSources.list(customerId)`, `.get(customerId, id)` and `.delete(customerId, id)` read and remove a customer's saved payment sources other than cards; removing one keeps it on the payments already made with it. A saved `PaymentSource` carries `payment_method_id`, and a saved card or source takes `expand: ['payment_method']`. `client.customers.get(id, { expand: ['credit_cards', 'payment_sources'] })` includes the customer's saved cards and sources.
