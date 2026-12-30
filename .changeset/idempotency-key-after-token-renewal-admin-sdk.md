---
"@spree/admin-sdk": patch
---

A request sent again after `onUnauthorized` renews the token keeps its idempotency key. Before, the second attempt got a new key, so a refund, a store credit or any other write whose first answer was lost could be made twice.
