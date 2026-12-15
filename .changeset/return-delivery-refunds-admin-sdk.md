---
"@spree/admin-sdk": minor
---

`client.orders.returns.refund()` accepts `delivery_amount`, the delivery charge to give back with the goods, tax included. The `Return` type adds `delivery_refund_total`, `delivery_refundable_total` (the most that can still go back for delivery) and `suggested_delivery_refund` (the cheapest standard delivery once the whole order has come back). `TaxLine` adds `return_delivery_line_id`.
