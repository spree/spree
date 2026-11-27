---
"@spree/sdk": patch
---

Added the `buyerIp` request option to the Store SDK, which sends the shopper's IP address in the `X-Spree-Buyer-IP` header. A storefront calling the Store API from its own server, with a publishable key marked as server-side, passes it so rate limits count each shopper separately instead of the whole shop as one visitor. `auth.login`, `customers.create`, `passwordResets.create` and `passwordResets.update` now accept request options too, so the option reaches the sign-in, sign-up and password reset limits.
