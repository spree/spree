---
"@spree/seller-sdk": patch
---

A request sent again after `onUnauthorized` renews the token keeps its idempotency key. Before, the second attempt got a new key, so a write whose first answer was lost could be made twice.
