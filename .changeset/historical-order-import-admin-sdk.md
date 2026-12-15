---
"@spree/admin-sdk": minor
---

Added the `orders` import type for historical orders from another platform. An orders import takes `payment_gateways` (each payment provider in the file mapped to a payment method id or `record_only`), `channel_id` and `market_id` on `client.imports.create()` and `client.imports.completeMapping()`, and returns `payment_gateway_values`, `unmapped_payment_gateways` and `suggested_order_number_start`. Added `client.imports.revert()`, which deletes what a completed import of orders created; `Import` gains `revertable` and `revert_kept`, and `ImportStatus` gains `reverting` and `reverted`. `Order` gains `imported` and `import_id`. Returns, exchanges, claims, order edits, invoices and resent confirmations on an imported order answer 422 with the code `order_imported`.
