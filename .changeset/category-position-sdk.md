---
"@spree/sdk": patch
---

`client.categories.list()` returns categories in the order the merchant set in the dashboard unless you pass `sort`, and `sort: 'position'` follows that order. `Category.position` is now the category's 0-based place among its siblings instead of always `0`.
