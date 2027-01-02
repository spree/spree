---
"@spree/sdk": patch
---

`store.get()` returns `seller_pages`: whether the storefront shows sellers. Check it before you link to a seller directory, a seller's profile or show who sells a product. It is off by default, and the seller endpoints answer either way.
