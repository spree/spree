---
"@spree/dashboard": patch
---

Edit prices no longer deletes a price when text such as `abc` is typed or pasted into a Price or Compare-at cell. The cell keeps its value and a message above the grid says the entry is not a price; clearing a cell still removes the price. A quantity break's quantity must be a whole number of 2 or more: text there used to be saved as the variant's own price. Saving a quantity break that has a price but no quantity is refused instead of replacing the variant's own price, and clearing a saved break's quantity removes the break.

Leaving the trailing blank row of a ladder empty no longer adds an empty break that showed as an unsaved change and could never be saved.
