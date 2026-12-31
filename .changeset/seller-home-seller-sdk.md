---
"@spree/seller-sdk": patch
---

Added `dashboard.sales({ since, until, currency })`, which returns the seller's total sales, orders, average order value, units sold and customers for a period and for each day in it, beside the period before, and `dashboard.counters()`, which lists the orders to ship, orders missing an invoice, and open returns, exchanges and claims.
