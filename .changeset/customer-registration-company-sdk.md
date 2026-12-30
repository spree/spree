---
"@spree/sdk": patch
---

`customers.create()` takes a `company` (`name`, `registration`, `custom_fields`) and registers it with the account. Both are created or neither is, and the result carries the `company`. It works without a session too, in stores that require a confirmed email before the first sign-in. Errors about the company are reported under `company.`, such as `company.name`.
