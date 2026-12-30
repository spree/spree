---
"@spree/mcp": minor
---

`createStoreMcpHandler` takes `checkoutPath`, which returns the path of the storefront page that hands an agent's cart to the shopper. The package puts the store's storefront URL setting in front of it and gives tools the whole link as `ctx.checkoutUrl(cart)`, for a UCP `continue_url`. The link is only given over `https`, or on a loopback host in development, since it carries the cart's token.
