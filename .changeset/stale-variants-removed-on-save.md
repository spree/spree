---
"@spree/dashboard-core": patch
---

Fixed the product form's Variants card keeping the variants it lists as "will be removed on save". After options are added to a saved product, variants that no longer match are now removed when the product is saved, unless **Keep all** is pressed. `VariantsCard` takes a `settled` counter that the page bumps after a successful save or a discard, and a `saving` flag that makes the card read-only while a save is in flight. Cancelling a variant's edit sheet or the bulk editor no longer replaces the saved variant at that row, so a later Discard brings back the right variants.
