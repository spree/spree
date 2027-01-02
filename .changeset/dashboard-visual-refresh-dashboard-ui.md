---
"@spree/dashboard-ui": patch
---

Added `IconTile`, the `Tint` type, `tintFor()` and a `tint` prop on `SectionTitle`, with `--tint-*` tokens behind them. `StatusBadge` is a tinted pill, buttons and badges are capsules, corners are rounder, text is 14px and lighter in weight, shadows are a hairline lift and cards have a 20px inset. The accent blue, `--brand-blue`, is a softer shade, small outline buttons are filled with grey, and the sidebar's current page is white with a fine edge. In dark mode each surface is lighter than the one under it: the page takes the new `--sheet` token and cards stand out from it. `Pagination` shows page numbers. Empty states have a grey icon, from the new `tint-neutral` utility.
