---
"@spree/admin-sdk": patch
---

Added the store's `seller_pages` setting, off by default: whether the storefront shows a seller directory, seller profiles and "Sold by" links. Turn it on with `store.update({ seller_pages: true })`.
