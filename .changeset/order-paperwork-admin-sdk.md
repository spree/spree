---
"@spree/admin-sdk": minor
---

Adds invoices and order documents. `client.orders.invoices.list(orderId)` lists an order's invoices, receipts and credit notes, and `client.orders.invoices.create(orderId, { kind, number, file_signed_id })` records one issued in another system: upload the PDF with `client.files.upload(file, { visibility: 'private' })` first. `client.sellerPayouts.invoices` (`list`, `create`) does the same for the commission invoices on a seller payout. `client.invoices` (`list`, `get`, `delete`, `resend`) reads every invoice in the store, deletes an upload the buyer has not been sent and emails one again. `client.orders.invoiceRequests.list(orderId)` lists the buyer's requests for an invoice. `client.orders.documents` (`list`, `create`, `update`, `delete`) holds an order's other paperwork, private to staff unless `customer_visible` is set. Adds the `Invoice`, `InvoiceRequest` and `OrderDocument` types.
