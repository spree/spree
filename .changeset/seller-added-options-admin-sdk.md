---
"@spree/admin-sdk": minor
---

`optionTypes.optionValues.create()` adds one value to an option type without replacing its list, so values added since the list was loaded are kept. Option types and values return `added_by_seller_id`, and `added_by_seller_name` with `expand: ['added_by_seller']`. The store has a `seller_option_additions` setting, and `optionTypes.list()` filters with `with_seller_additions`.
