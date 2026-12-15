---
"@spree/dashboard": minor
---

Added importing historical orders from another platform: **Orders → Import** takes a CSV of past orders. A step in the import maps each payment provider in the file to one of the store's payment methods, or to record only, and can set the channel and market for orders that name none. A completed orders import offers **Revert import**, which deletes the orders it created and lists the ones it kept because they changed in Spree since, and offers to start Spree's own order numbers above the imported ones. An imported order shows an **Imported** badge and offers only refunds, cancellation, shipping, notes and tags: returns, exchanges, claims, edits, manual discounts and fees, invoices and resending the confirmation are hidden. **Settings → Store → Start numbering at** can now be raised after numbering has started, which moves numbering forward.
