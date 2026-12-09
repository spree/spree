---
"@spree/dashboard-core": patch
---

The product form's bulk prices sheet no longer removes a variant's price when text such as `abc` is typed or pasted into a Price cell, or clears a compare-at price the same way. The cell keeps its value and a message above the grid says the entry is not a price.
