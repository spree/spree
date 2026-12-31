---
"@spree/admin-sdk": patch
---

`OrderGroup.payments` is optional: an order group leaves its payments out for a caller without `read_payments`. `Return.labels`, `Return.documents` and `Return.deliveries` are optional too: a return leaves them out for a caller without `read_fulfillments`.
