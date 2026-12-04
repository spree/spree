---
"@spree/dashboard-core": minor
---

`OrderDocumentsCard` shows a Generate menu when the panel's API client registers `orderPaperwork.invoices.generate`, takes `canGenerate` to hide it on an order someone else invoices, and takes `notice` to show what invoicing still needs at the top of the Invoices section. `InvoiceUploadSheet` asks only for the file, its type and its number, keeps the dates and totals under "More details", and takes `totalRequired` for a document with no order to take the total from. In `PanelInvoiceCreateParams`, `issued_on` and `total` are now optional, and `external_reference` is removed. An invoice's row menu shows its metadata and external references. `AddressFormDialog` takes `companyHidden`, for a business address edited beside its owner's own name field. Adds `Subject.BusinessEntity`, `useGenerateOrderInvoice` and `canGenerateOrderInvoices`.
