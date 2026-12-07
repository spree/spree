---
"@spree/seller-sdk": minor
---

Adds invoices and documents on a seller's own orders. `client.orders.invoices.list(orderId)` lists the order's invoices, receipts and credit notes, and `client.orders.invoices.create(orderId, { kind, number, file_signed_id })` records one from the seller's invoicing software: upload the PDF with `client.files.upload(file, { visibility: 'private' })` first. A credit note also states its `total`. `client.orders.invoiceRequests.list(orderId)` lists the buyer's requests for an invoice. `client.invoices.list` and `client.invoices.get` read every invoice on the seller's orders and the commission invoices the marketplace issued them. `client.invoices.delete` and `client.invoices.resend` act only on invoices the seller issued. `client.orders.documents` (`list`, `create`, `update`, `delete`) holds the order's other paperwork, private unless `customer_visible` is set. Adds the `Invoice`, `InvoiceRequest` and `OrderDocument` types.
