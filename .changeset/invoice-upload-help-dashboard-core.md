---
"@spree/dashboard-core": patch
---

Fix: the "More details" help in `InvoiceUploadSheet` said the issue date comes from the order. An uploaded invoice's issue date defaults to the day of the upload in the store's time zone unless another date is entered, and the help now says so, in every language. It also says to enter the net total and tax when changing the total, since only a blank total is filled from the order. The form for a document with no order (`totalRequired`, used for a commission invoice on a seller payout) showed no help at all and now says the same about its issue date.
