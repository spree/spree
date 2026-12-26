---
"@spree/mcp": minor
---

Shopping agents can now fill a cart and start a checkout. `defaultStoreTools` gains the Universal Commerce Protocol tools `create_cart`, `get_cart`, `update_cart`, `cancel_cart`, `create_checkout`, `get_checkout`, `update_checkout`, `cancel_checkout` and `get_order`, and the store's profile lists them. The server takes no payment: a checkout answers with a `continue_url`, where the shopper finishes on the storefront, so set `checkoutPath` to offer it. Set the new `orderPath` too: it returns the path of the storefront page that shows an order, which agents get as the order's `permalink_url` and tools as `ctx.orderUrl(cart)`. Each cart records the agent that started it. A custom tool gets the same cart and order calls on `ctx.store`.
