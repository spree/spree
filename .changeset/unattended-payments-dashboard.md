---
"@spree/dashboard": patch
---

An order's Add payment dialog now offers a payment method that needs a saved card only when the method can charge one with no buyer present. Methods that take payment only at checkout, such as PayPal, are left out. A saved-card payment that was never authorized, or was declined, offers Authorize and Capture in its menu and details; once authorized it offers Capture, and when its capture was refused, Retry capture.
