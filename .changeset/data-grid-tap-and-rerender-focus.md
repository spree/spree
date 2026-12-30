---
"@spree/dashboard-ui": patch
---

Data grid cells on a touch screen open for editing when tapped, so iOS shows its on-screen keyboard. Before, a tapped price stayed read-only while it took focus, and iOS raises no keyboard for a read-only field; with no double-click on iOS either, prices could not be edited at all. A touch that turns into a scroll does not leave a cell in edit mode, and tapping one cell while another is being edited saves the first.

Data grid cells also stay mounted when the table's columns are rebuilt. A caller rebuilding its columns on every render — the product form's Prices card does — replaced every input, so a price clicked just before the form re-rendered lost its focus and ignored what was typed next.
