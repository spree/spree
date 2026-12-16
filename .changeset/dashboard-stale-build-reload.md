---
"@spree/dashboard-core": patch
"@spree/dashboard": patch
"@spree/seller-dashboard": patch
---

A dashboard tab left open across a deploy reloads into the new build when it next opens a page whose code the deploy removed, instead of showing "Failed to fetch dynamically imported module" with a "Try again" that could never succeed. A reload that fails the same way moments later shows the error, and "Try again" there reloads the page.
