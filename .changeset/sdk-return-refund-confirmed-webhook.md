---
"@spree/sdk": patch
---

Added the `return.refund_confirmed` webhook event to the typed webhook events and schemas. It fires once the money for a refunded return has actually gone back. That is straight after `return.refunded` when the payment provider refunds at once, or when a provider that confirms refunds later, such as Adyen, has answered every refund of the return. Send your own "return refunded" email from it rather than from `return.refunded`.
