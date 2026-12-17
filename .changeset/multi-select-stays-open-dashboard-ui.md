---
"@spree/dashboard-ui": patch
---

A multi-select `Combobox` keeps its list open after an item is picked from a search, as it already did without a search, until the user clicks outside or presses Escape. In `ResourceMultiAutocomplete`, holding Shift while clicking an item also keeps the search text, so several results of one search can be picked in a row.
