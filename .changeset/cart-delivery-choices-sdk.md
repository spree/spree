---
"@spree/sdk": minor
---

`carts.update()` takes `fulfillments`, a list of `{ id, selected_delivery_rate_id }`, so the delivery rates of every fulfillment can be chosen in one call, together with other changes to the cart.
