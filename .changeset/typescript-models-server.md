---
"@spree/server": minor
---

Added `@spree/server/db`, typed Drizzle models of Spree's tables with a read-only connection, for scripts and handlers that run on your server. This first version covers carts, orders, line items, customers, addresses, products, variants and media, with their custom fields, external references, files and translations. IDs are the prefixed ones the API uses, amounts are strings, and values Rails encrypted are decrypted with the same keys. An app that replaced `Spree.customer_class` can use its own customers table. The models are unstable: they follow the schema of the Spree release they ship with, so keep `@spree/server` on the same version as your Spree gems.
