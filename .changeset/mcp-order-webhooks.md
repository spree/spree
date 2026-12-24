---
"@spree/mcp": minor
---

Added `serveUcpOrder(request)`, which a storefront mounts at `POST /mcp/orders`. The Spree API posts an order there before it reports it to the agent it began in, and gets the same order back as a Universal Commerce Protocol order, which it signs and sends. Without the route, agents get no order updates.
