---
"@spree/sdk": minor
"@spree/admin-sdk": minor
"@spree/seller-sdk": minor
"@spree/dashboard-core": patch
---

The generated Zod schemas now validate closed enums and code lists against their values. A country, currency or locale code, a weight or dimension unit, or a value of an enum such as `capture_method` that is not on the list fails to parse instead of passing as any string. Enums that extensions may extend, such as statuses, still accept any string. The dashboard's country, currency and locale form fields also check the code against the list, not only its shape.
