---
"@spree/admin-sdk": minor
---

Added `agenticShopping.get()`, which answers what is left to do before shoppers' AI agents can browse the store and pay in it: each step with its status, what is missing as requirement codes, the store's address for agents, and the setup of each payment method the storefront offers. Pass `refresh: true` to check the storefront again.
