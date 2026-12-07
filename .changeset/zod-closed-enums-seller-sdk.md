---
"@spree/seller-sdk": minor
---

The Zod schemas exported from `@spree/seller-sdk/zod` now check closed enums and code lists against their values. A country, currency or locale code, a weight or dimension unit, or a value of a closed enum such as `capture_method` that is not on the list now fails to parse, where before any string passed. Enums that extensions may add values to, such as statuses, still accept any string.
