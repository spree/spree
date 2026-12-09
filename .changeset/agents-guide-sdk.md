---
"@spree/sdk": patch
---

The package now ships an `AGENTS.md` for coding agents: how to create a client, the old Storefront API v2 SDK names and what replaces them, the conventions that cause most mistakes, and where the full docs and the OpenAPI spec are. It also ships `flows/checkout.ts`, a type-checked guest checkout from an empty cart to a placed order, paid directly or through a gateway's payment session. The README says the package replaces `@spree/storefront-api-v2-sdk` and links the migration guide.
