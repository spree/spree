---
"@spree/sdk": patch
---

Added company registration and a reason for hidden prices.

- `companies.create({ name, registration })` registers a company and makes the signed-in customer its Admin.
- `customers.create({ ..., company })` registers a company together with the account, for a single business sign-up form.
- Products, variants, carts, orders and line items carry `pricing_access`, which says why their prices are `null`: `login_required`, `company_required`, or a code an extension adds.
- Added the `company.registered` webhook event type.
