---
"@spree/admin-sdk": patch
---

`ApiKey` now has `server_side`, and `client.apiKeys.create` and `client.apiKeys.update` accept it for publishable keys. New publishable keys are server-side unless created with `server_side: false`. A server-side key may send each shopper's IP address in the `X-Spree-Buyer-IP` header, so it must only be used from a server.
