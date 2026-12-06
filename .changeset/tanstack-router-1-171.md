---
"@spree/dashboard": patch
"@spree/seller-dashboard": patch
---

The dashboard and seller panel now need `@tanstack/react-router` 1.171 or later. The router plugin they ship with requires it, and an app on 1.170 ended up with two copies of the router that fail to type check. Upgrade the router in your host app alongside this release.
