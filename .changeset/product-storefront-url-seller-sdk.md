---
"@spree/seller-sdk": minor
---

`Product` gains `storefront_url`, the address of the product's page on the store's storefront. It is `null` when the store has no storefront URL setting, so a link is never built on the API's own host.
