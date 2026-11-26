---
"@spree/dashboard": patch
---

Creating a publishable key in Settings → API keys now offers a **Server-side key** checkbox, for a storefront that calls Spree from its own server. The help text warns that such a key must never be shipped to a browser or app. Server-side keys carry a badge in the list.
