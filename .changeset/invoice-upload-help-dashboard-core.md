---
"@spree/dashboard-core": patch
---

Fix: the "More details" help in `InvoiceUploadSheet` said the issue date comes from the order. An uploaded invoice's issue date is the day of the upload, and the help now says so, in every language. The form for a document with no order (`totalRequired`, used for a commission invoice on a seller payout) showed no help at all and now says the same about its issue date.
