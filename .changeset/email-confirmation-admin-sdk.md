---
"@spree/admin-sdk": patch
---

Companies carry `awaiting_email_confirmation`, true while a company can't trade because the customer who registered it hasn't confirmed their email address. Customers carry `email_confirmed` and `email_confirmed_at`, and the store accepts `require_customer_email_confirmation`, off by default: new customers then confirm their address before they can sign in with a password. A company a customer registers always waits for it.

`companies.memberships.create()` with a `customer_email` now adds a customer directly only when they have confirmed that address, and sends an invitation otherwise. A `customer_id` still adds them directly.
