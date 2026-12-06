---
"@spree/dashboard-core": minor
---

Adds the shared order paperwork components. `OrderDocumentsCard` shows an order's Invoices and Documents sections, with the buyer's open invoice request, uploads, downloads, sending an invoice again and deleting. `InvoiceUploadSheet` is its upload form, also used for commission invoices on a seller payout. A panel supplies the calls by registering `orderPaperwork` (`PanelOrderPaperwork`) on its API client. Adds `InvoiceKindBadge` and `invoiceKindLabel`, `useDownload` for files served only with credentials, and the hooks behind the card: `useOrderInvoices`, `useOrderInvoiceRequests`, `useOrderDocuments` and their create, update, delete and resend mutations.
