---
"@spree/dashboard-ui": patch
---

Holding Shift while picking an item in a multi-select `Combobox` keeps its list open and keeps the search text, so several results of one search can be picked in a row. A plain pick works as before. `isShiftPress(event)` tells a caller that clears its own search on a pick when to leave it in place.
