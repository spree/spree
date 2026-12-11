---
"@spree/cli": patch
---

`spree add klaviyo` now requires `spree_klaviyo` at the project's Spree version or newer, since Klaviyo ships with Spree from 6.1. Before, it resolved to the 1.x gem, which does not run on Spree 6. On Spree 6.0 the command stops before it changes anything and says to upgrade first, because no `spree_klaviyo` release runs on 6.0.
