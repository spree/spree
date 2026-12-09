---
"@spree/admin-sdk": patch
---

`client.orders.update` documents that `market_id`, `channel_id` and `currency` are fixed once an order is created: sending another value is refused with a 422, while sending the current one is accepted. `locale` can still change, to a language the order's market offers.
