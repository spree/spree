---
"@spree/mcp": minor
---

The store server checks agents' signatures. A checkout call, or one that creates a cart or checkout, signed with UCP message signatures is checked against the keys in the agent's profile and the store's own `/mcp` address. The cart then shows the agent as verified, and a bad signature is refused. Unsigned calls are served as before. The profile is fetched from public `https` addresses only, with time and size limits. `buildUcpProfile` and `serveUcpProfile` publish the store's public signing key in `keys`.
