---
"@spree/admin-sdk": minor
---

`client.customFields(type, id)` now reaches six more record types: `return`, `exchange`, `claim`, `fulfillment`, `option_value` and `supplier`. `expand: ['custom_fields']` now works on exchanges, product types, promotions, purchase orders, stock transfers, suppliers, tax rates and the store, and their types carry an optional `custom_fields`.
