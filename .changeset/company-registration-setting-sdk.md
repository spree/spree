---
"@spree/sdk": patch
---

`store.get()` returns `company_registration`: whether customers can register a company with the store. Check it before showing a registration form. It is off by default, and while it is off `companies.create()` fails with the code `company_registration_disabled`.
