---
"@spree/admin-sdk": minor
---

Added `client.carts.list()` and `client.carts.get()`, which read carts that never became an order as `CartSummary`: email, buyer name, customer id, item count, total and currency, when each cart was started and last changed, and its `status`, `active` or `abandoned` (`CartStatus`). A cart is abandoned once it has not changed for the store's abandoned-cart window, the rule the reports use. Filter with `with_status: ['abandoned']`. `carts` is a new export type for `client.exports.create()`, with a status column; it never holds a completed cart. Both need `read_orders`.
