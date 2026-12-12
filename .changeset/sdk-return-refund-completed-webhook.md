---
"@spree/sdk": patch
---

Added the `return.refund_completed` and `refund.completed` webhook events to the typed webhook events and schemas.

- `return.refund_completed` fires once a refunded return's refunds are settled and money has actually gone back. That is straight after `return.refunded` for store credit or a refund the payment provider completes at once. For a provider that confirms refunds later, such as Adyen, it is when the provider has answered every refund of the return. Send your own "return refunded" email from it rather than from `return.refunded`.
- `refund.completed` fires once per refund when its money has gone back, either at once or when the provider confirms a refund that fired `refund.requested`.
