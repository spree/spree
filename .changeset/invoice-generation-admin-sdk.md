---
"@spree/admin-sdk": minor
---

Adds `client.businessEntities` (`list`, `get`, `create`, `update`, `delete`): the companies a store sells as, each with its legal name, registration number, address, tax identifiers and the number formats of its invoices, receipts and credit notes. Adds `client.orders.invoices.generate(orderId, { kind, amount, original_invoice_id })`, which numbers the document from the business entity's series and creates its PDF. `Market` gains `business_entity_id` and `Store` gains `auto_issue_invoices`, both writable. `InvoiceCreateParams` now requires only `kind`, `number` and `file_signed_id`: the dates and totals default from the order, except for a credit note and a commission invoice, which still state `total`. An invoice's `issuer_type` is `business_entity` or `seller`.
