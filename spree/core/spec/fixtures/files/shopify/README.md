# Shopify export fixtures

Made-up rows in the header layouts of Shopify's product and customer CSV exports, for the Shopify import presets.

## Confirmed from Shopify's help pages (2026-12-15)

- `products_current.csv`: every header is listed on https://help.shopify.com/en/manual/products/import-export/using-csv, except `Option2 name` and `Option2 value`. The page names only `Option1 name` / `Option1 value` in its table and mentions `Option2 value` in passing.
- `customers_current.csv`: every header is listed on https://help.shopify.com/en/manual/customers/import-export-customers.

## Not confirmed

- **All of `products_legacy.csv` and `customers_legacy.csv`.** These are the older export headers (`Handle`, `Body (HTML)`, `Variant SKU`, `Variant Grams`, `Variant Inventory Policy`, `Image Src`, `Variant Image`, `Address1`, `Accepts Marketing`, …), written from past exports. Shopify's current help pages no longer list them.
- **Option names on later variant rows.** The fixtures leave them blank after a product's first row, as past exports did. The help page does not say.
- **The leading apostrophe on `Default Address Zip`, `Default Address Phone` and `Phone`.** Spreadsheet tools add one so leading zeros survive. The help page does not mention it.
- **The metafield header `Material (product.metafields.custom.material)`.** The help page writes the format as `NAME; (product.metafields.custom.KEY)`, so the exact separator before the parenthesis is uncertain. The preset matches on the parenthesised part.
