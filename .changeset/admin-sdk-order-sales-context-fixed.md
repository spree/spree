---
"@spree/admin-sdk": patch
---

`OrderUpdateParams` no longer has `market_id`, `channel_id` or `currency`: an order's market, channel and currency are set by `client.orders.create` and fixed for its life. `locale` can still change through `client.orders.update`, to a language the order's market offers.
