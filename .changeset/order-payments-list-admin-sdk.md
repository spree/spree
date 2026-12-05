---
"@spree/admin-sdk": minor
---

`PaymentSource` carries `type` (what the customer paid with, such as `klarna` or `ideal`) and `display_name`. `CreditCard` carries `wallet_type`, such as `apple_pay`, when the card was paid through a wallet. `Payment` carries `refundable_amount`, what can still be refunded on it. `client.customers.paymentSources.list(customerId)` and `.get(customerId, id)` read a customer's saved payment sources other than cards. A saved `PaymentSource` carries `payment_method_id`, and a saved card or source takes `expand: ['payment_method']`.
