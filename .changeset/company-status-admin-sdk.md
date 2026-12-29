---
"@spree/admin-sdk": patch
---

Companies have a `status`: `pending`, `active`, `suspended`, `denied` or `closed`. Change it with `companies.approve()`, `companies.deny()`, `companies.suspend()` and `companies.close()`. The store's `auto_approve_companies` setting, off by default, decides whether a company a customer registers is active right away or waits as `pending`.
