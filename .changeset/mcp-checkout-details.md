---
"@spree/mcp": minor
---

Shopping agents can now fill in a checkout. `create_checkout` and `update_checkout` take the buyer's email, a shipping address, a delivery option for each parcel and discount codes, and the cart tools take the email and codes. The store's profile lists the Universal Commerce Protocol fulfillment and discount extensions. A checkout is `incomplete` while the agent can still send something, with a message naming each field, and `requires_escalation` once only the shopper can go on. It links to the store's written policies, and tools get those addresses from `ctx.policyUrl(slug)`.
