---
"@spree/sdk": patch
---

A customer who registers a company confirms their email address before the company gets prices or orders.

- `emailConfirmations.confirm(token)` confirms the address with the token from the email. The email links to `/account/confirm-email?token=…` on your storefront.
- `emailConfirmations.create({ email })` sends the email again, and answers the same for every address.
- `pricing_access` can be `email_confirmation_required`, for the customer who has to confirm. Checkout requirements use the same code, and so does the error when that customer invites a member.
- Customers carry `email_confirmed`.
- Companies carry `awaiting_email_confirmation`, true for the customer who has to confirm before the company can trade, and false for their colleagues. Use it on channels other than `company_required`, which don't send the code.
- The `customer.email_confirmation_requested` and `customer.email_confirmed` webhook events are typed.
