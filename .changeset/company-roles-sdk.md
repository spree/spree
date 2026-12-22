---
"@spree/sdk": minor
---

Added company roles. Each company carries the signed-in buyer's `permissions`; show or hide company pages by those, never by a role's name.

- `companies.list()` returns every company the buyer may act for, divisions included.
- `companies.roles.list()` returns the roles the signed-in member may give, for a role picker.
- `companies.members.update()` changes a member's role, and adding a member accepts `role_id` (Buyer when left out).
- Company members and invitations carry `role_id` and `role`.
- Added the `company_membership.created`, `company_membership.updated` and `company_membership.deleted` webhook event types.

Existing members become Buyers when the server is upgraded, so they can no longer edit the company, manage its members or see colleagues' orders until someone makes them an Admin.
