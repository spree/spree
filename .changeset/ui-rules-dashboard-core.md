---
"@spree/dashboard-core": patch
---

The resource picker sheet's list uses the subtle divider between rows. Its "Select all matching" action is a ghost button instead of a link-styled one. `OrderDocumentsCard` shows each invoice and document file as a `FileDownload` attachment with its type icon, format and size. `formatFileSize` now comes from `@spree/dashboard-ui` and is still exported from here. Clicking the drop zone of `FileUploadField` no longer scrolls the page layout out of place. An invoice that has not been sent offers "Send" in its menu, not "Send again". Sending an invoice asks first, naming the invoice and, when given `customerEmail`, the address it goes to.
