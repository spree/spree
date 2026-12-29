---
"@spree/sdk": patch
---

Added company registration and a reason for hidden prices.

- `companies.create({ name, registration })` registers a company and makes the signed-in customer its Admin.
- `companies.create()` and `companies.update()` also take `custom_fields`, values for the company fields shoppers fill in. `customFieldDefinitions.list({ resource_type_eq: 'company' })` lists them.
- Products, variants, carts, orders and line items carry `pricing_access`, which says why their prices are `null`: `login_required`, `company_required`, `approval_pending`, or a code an extension adds.
- Companies carry a `status`. A new one is `pending` until staff approve it, unless the store approves companies automatically.
- Added the `company.registered`, `company.approved`, `company.denied`, `company.suspended` and `company.closed` webhook event types.
