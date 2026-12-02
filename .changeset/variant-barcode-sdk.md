---
"@spree/sdk": minor
---

The `Variant` type gains `barcode` (string or `null`), the variant's GTIN as printed on its packaging (UPC, EAN or ISBN). `client.products.get` and `client.products.list` return it on each variant when you pass `expand: ['variants']` or `expand: ['default_variant']`, so a storefront can publish it as `gtin` in product structured data.
