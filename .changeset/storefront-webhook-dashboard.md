---
"@spree/dashboard": minor
---

The Storefront & checkout settings page and the Webhooks page offer to connect the storefront's webhook once a storefront URL is set. One click creates the endpoint, shows its secret with where to set it, and sends a test event that shows what the storefront answered. When the storefront URL changes, they offer to update or replace the endpoint, and an endpoint that misses catalog events can have them added. It works through the existing store and webhook endpoint APIs.
