---
"@spree/sdk": patch
---

`Order` now has `manual_discounts`: the discounts staff gave on a placed order, each with its label, amount and the line it applies to. `discount_total` counts promotions only, so a storefront needs these rows, beside `fees`, to show how an order adds up to its total.
