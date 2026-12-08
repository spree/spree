---
"@spree/dashboard": patch
---

Publishable keys in Settings → API keys now have a **Server-side key** setting, for a storefront that calls Spree from its own server. It is ticked by default when creating a key and can be switched on an existing key from its edit sheet, so a current storefront can move over without a new key. The help text says to turn it off for a key used in a browser or app. Server-side keys carry a badge in the list.
