---
"@spree/admin-sdk": minor
---

Added company roles: `companies.roles.list()` returns a company's roles with their `permissions`, and `companies.memberships.update()` changes a member's role. `companies.memberships.create()` accepts `role_id` (Buyer when left out), and company members and invitations carry `role_id` and `role`.
