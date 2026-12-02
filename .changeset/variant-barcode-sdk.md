---
"@spree/sdk": minor
---

The `Variant` type gains `barcode` (string or `null`), the variant's barcode, which is usually its GTIN (UPC, EAN or ISBN-13). `client.products.get` and `client.products.list` return it on each variant when you pass `expand: ['variants']` or `expand: ['default_variant']`. The value is returned as the merchant stored it, so check that it is a valid GTIN (8, 12, 13 or 14 digits with a correct check digit) before you publish it as `gtin` in product structured data.
