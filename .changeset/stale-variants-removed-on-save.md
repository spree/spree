---
"@spree/dashboard-core": patch
---

Fixed the product form's Variants card keeping the variants it lists as "will be removed on save". After options are added to a saved product, variants that no longer match are now removed when the product is saved, unless **Keep all** is pressed.
