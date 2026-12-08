---
"@spree/sdk": minor
---

Adds the buyer's side of an order's paperwork. `client.orders.invoices.list(orderId)` lists the order's invoices, receipts and credit notes, each with a `download_url` to fetch with the buyer's credentials. `client.orders.invoiceRequests.create(orderId, { company_name, tax_id, billing_address })` asks for an invoice, and `client.orders.invoiceRequests.list(orderId)` shows whether a request is open. `client.orders.documents.list(orderId)` lists the documents the buyer may see, and `client.orders.documents.upload(orderId, file)` followed by `client.orders.documents.create(orderId, { label, file_signed_id })` adds the buyer's own, such as a purchase order. Every call takes a customer's `token` or a guest's order token as `spreeToken`. Adds the `Invoice`, `InvoiceRequest` and `OrderDocument` types.
