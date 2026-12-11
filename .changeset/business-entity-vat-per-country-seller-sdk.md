---
"@spree/seller-sdk": minor
---

An `Invoice` now has `issuer_tax_identifiers`, the issuer tax numbers a generated document printed as a list of `{ kind, value }`. It is `null` for an uploaded invoice.
