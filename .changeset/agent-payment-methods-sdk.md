---
"@spree/sdk": minor
---

Added `agentPaymentMethods.list()`, which lists the payment methods shoppers' AI agents can pay with, without a cart. Each entry of a handler's `instruments` is an object with a `type`, and `config` or `constraints` when the handler's schema asks for them.
