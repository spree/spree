---
"@spree/admin-sdk": minor
---

Added `client.store.storefrontWebhook` with `get()`, `create()` and `update()`. `get()` reports whether the store's Next.js storefront receives webhooks (`status`: `not_configured`, `not_connected`, `connected`, `incomplete` or `outdated`). `create()` connects it and returns the endpoint's `secret_key` once, and `update()` points an endpoint at an old storefront URL to the current one, or adds the events an endpoint at the storefront URL misses.
