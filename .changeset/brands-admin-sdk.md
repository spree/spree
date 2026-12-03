---
"@spree/admin-sdk": minor
---

Added `brands` with `list`, `get`, `create`, `update` and `delete`, and the `Brand` type. Products take an optional brand: `brand_id` on create and update, `brand_id` on every product, `expand: ['brand']` to embed it, and `brand_id_eq` and `brand_id_in` filters on `products.list`.
