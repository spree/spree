---
"@spree/mcp": minor
---

Shopping agents can now pay. The new `complete_checkout` tool takes one instrument from a payment provider, pays for the checkout and places its order; the same call sent again never charges twice. A checkout with nothing missing is `ready_for_complete` when the store and the agent's own UCP profile share a way to pay, and the checkout and the store's profile list those in `payment_handlers`. An agent that cannot pay still gets the `continue_url`. Custom tools read the agent's profile with `ctx.agentProfile()`, and pay through `ctx.store.carts.paymentSessions` and `ctx.store.carts.complete`.
