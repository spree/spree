---
"@spree/sdk": minor
"@spree/admin-sdk": minor
"@spree/seller-sdk": minor
---

`Product` gains `storefront_url`, the address of the product's page on the store's storefront. It is `null` when the store has no storefront address, so a link is never built on the API's own host.
