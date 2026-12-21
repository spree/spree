---
"@spree/sdk": minor
---

Added `carts.rotateToken()`, which replaces a guest cart's token. A storefront calls it when a buyer continues from a shopping agent's checkout link, so the link and the agent's copy of the token stop opening the cart. Pass `idempotencyKey` to make it safe to retry: a retry with the same key gets the same new token. `carts.update()` also takes `replace_items: true`, which makes `items` the whole cart, and `discount_codes`, the full list of codes. The cart gains `checkout_url` and `agent_name`.
