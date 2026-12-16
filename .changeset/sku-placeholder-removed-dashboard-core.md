---
"@spree/dashboard-core": patch
---

Removed the SKU field's "PRODUCT-RED-S" placeholder. It looked like a SKU already assigned to the variant, so an empty SKU read as a real one.
