---
"@spree/dashboard-core": patch
---

Added `holdsPermission(keys, key, fallback)`, which checks a catalog permission key and leaves a custom ability that defines no keys to its own rules, and the `Subject.ShippingLabel` permission subject.
