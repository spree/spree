---
"@spree/admin-sdk": patch
---

`client.orders.complete()` accepts `skip_requirements: true`, which completes an order that lacks items, an email, a shipping address or a delivery method. It needs the `write_order_overrides` permission.
