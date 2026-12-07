---
"@spree/dashboard": patch
---

An order's Add payment dialog now offers a payment method that needs a saved card only when the method can charge one with no buyer present. Methods that take payment only at checkout, such as PayPal, are left out. A failed payment charged on a saved card can be retried from its menu or its details.
