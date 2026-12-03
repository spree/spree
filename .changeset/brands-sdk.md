---
"@spree/sdk": minor
---

Added the `Brand` type and `brand_id` on products. `expand: ['brand']` embeds the brand's name and slug, and `products.list` filters by brand with `brand_id_eq` and `brand_id_in`. The brands list and lookup by slug are on the Store API at `/brands`, with no SDK method yet.
