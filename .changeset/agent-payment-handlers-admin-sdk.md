---
"@spree/admin-sdk": minor
---

Added `paymentMethods.testAgentPayment(id)`, which runs a test payment for AI agents in the provider's test mode and creates no order. A payment method also has `agent_payments_supported`, `agent_payments_enabled`, which `paymentMethods.update()` accepts on a method that supports agent payments, and `agent_payment_handlers`. Pass `expand: ['agent_payment_requirements']` to `paymentMethods.get()` or `list()` for what the provider still needs before agents can pay.
