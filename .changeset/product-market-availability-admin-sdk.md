---
"@spree/admin-sdk": minor
---

Products gain `market_availability` (`all`, `all_except` or `only`) and `market_ids`, which say which markets may see and buy a product. Both are read on `Product` and written through `products.create` and `products.update`; a restricted mode needs at least one market.
