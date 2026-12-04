---
"@spree/seller-sdk": minor
---

`OrderDocument` gains `can_be_changed`: true only for a document the seller's own team uploaded, the only ones the Seller API lets them show, hide or delete. `client.invoices.resend` is refused with 422 when nobody would receive the email.
