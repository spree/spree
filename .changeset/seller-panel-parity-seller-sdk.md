---
"@spree/seller-sdk": patch
---

Added `client.returns.list`, `client.exchanges.list` and `client.claims.list`, which list a seller's returns, exchanges and claims across orders. Each record now has `order_number`, `currency` and `created_at`; a team member has `status` and `last_active_at`. `client.exports.create` accepts `invoices`.
