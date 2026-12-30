---
"@spree/sdk": patch
---

A customer who registers a company has to confirm their email address before it gets prices or orders. A store can also require it before new customers sign in, which is off by default.

- `customers.create()` returns the new `CustomerRegistration` type: `token` and `refresh_token` are `null` when the store requires confirmation, so check `token` before starting a session.
- `auth.login()` fails with `email_confirmation_required` until the customer has confirmed.
- `emailConfirmations.confirm(token)` confirms the address with the token from the email. The email links to `/account/confirm-email?token=…` on your storefront.
- `emailConfirmations.create({ email })` sends the email again, and answers the same for every address.
- `pricing_access` can be `email_confirmation_required`, for the customer who has to confirm. Checkout requirements use the same code, and so does the error when that customer invites a member.
- Customers carry `email_confirmed`.
- Companies carry `awaiting_email_confirmation`, true for the customer who has to confirm before the company can trade, and false for their colleagues. Use it on channels other than `company_required`, which don't send the code.
- The `customer.email_confirmation_requested` and `customer.email_confirmed` webhook events are typed.
