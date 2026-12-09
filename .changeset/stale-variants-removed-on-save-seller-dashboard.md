---
"@spree/seller-dashboard": patch
---

The product page clears the Variants card's "will be removed on save" list after a successful save or a Discard. After a save, Discard now goes back to the saved product instead of the page as first loaded, so it no longer brings back a variant the save removed.
