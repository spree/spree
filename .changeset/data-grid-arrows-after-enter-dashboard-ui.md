---
"@spree/dashboard-ui": patch
---

The arrow keys move around the data grid again right after Enter commits a cell. The grid had read that same Enter as a request to edit the cell below, which opened it for typing, so the arrow keys only moved its caret. The grid's keyboard shortcuts now skip any key a cell has already handled.
