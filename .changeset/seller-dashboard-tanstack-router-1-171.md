---
"@spree/seller-dashboard": patch
---

The seller panel now needs `@tanstack/react-router` 1.171 or later. The router plugin it ships with requires it, and an app on 1.170 ended up with two copies of the router that fail to type check. Upgrade the router in your host app alongside this release.
