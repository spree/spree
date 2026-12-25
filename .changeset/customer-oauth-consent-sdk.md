---
"@spree/sdk": patch
---

Added customer sign-in for shopping agents. `oauth.authorization()`, `oauth.approve()` and `oauth.deny()` back a storefront's consent page, where a signed-in customer connects an agent to their account. `customer.oauthGrants.list()` and `customer.oauthGrants.delete()` show the customer what they connected and disconnect it.
