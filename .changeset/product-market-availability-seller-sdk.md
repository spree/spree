---
"@spree/seller-sdk": minor
---

Sellers can keep a product out of chosen markets: `client.markets.list()` returns the marketplace's markets, and `Product`, `products.create` and `products.update` gain `market_availability` (`all`, `all_except` or `only`) and `market_ids`.
