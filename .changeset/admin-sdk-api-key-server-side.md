---
"@spree/admin-sdk": patch
---

`ApiKey` now has `server_side`, and `client.apiKeys.create` accepts it for publishable keys. A server-side key may send each shopper's IP address in the `X-Spree-Buyer-IP` header, so it must only be used from a server.
