---
"@spree/sdk": patch
---

A company's orders can be opened, not only listed.

- `companies.orders.get()` returns one of the company's orders, whoever placed it, for members with `read_company_orders`. Everyone else finds only their own.
- `companies.orders.invoices.list()` and `companies.orders.documents.list()` return its invoices and the documents the merchant shared. Files the buyer uploaded themselves are listed only for the buyer.
- Orders read through a company carry `buyer`, with the `id` and `full_name` of the customer who placed it, so a storefront can show who placed each one and mark the signed-in customer's own.
- Company members carry `full_name`.
