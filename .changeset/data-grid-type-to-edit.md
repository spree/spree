---
"@spree/dashboard-ui": patch
---

Typing into a selected data grid cell now starts editing it with what was typed, the way a spreadsheet does. Before, a clicked price, quantity or text cell ignored every keystroke until it was double-clicked or Enter was pressed, so the product form's Prices card looked unresponsive. Space does not start an edit, so it cannot blank a value by accident. Double-click and Enter still select the whole value for replacement.
