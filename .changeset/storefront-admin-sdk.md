---
"@spree/admin-sdk": minor
---

Added `storefront`: `get()` answers the storefront URL and whether storefront sync works, `update()` saves the URL, allows it to call the Store API and turns sync on, and saves who can browse, guest checkout, company registration, approval and email confirmation, seller pages, the confirmation step and the address fields, `check()` sends the storefront a test event, and `renewKey()` gives it a new sync key.
