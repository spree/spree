---
"@spree/seller-dashboard": patch
---

A seller panel tab left open across a deploy reloads into the new build when it next opens a page whose code the deploy removed. Before, it showed "Failed to fetch dynamically imported module", and "Try again" could never succeed.
