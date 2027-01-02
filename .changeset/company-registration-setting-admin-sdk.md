---
"@spree/admin-sdk": patch
---

Added the store's `company_registration` setting, off by default: whether customers can register a company on the storefront. Turn it on with `store.update({ company_registration: true })`.
