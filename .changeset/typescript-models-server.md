---
"@spree/server": minor
---

Added `@spree/server/db`, typed Drizzle models of Spree's tables with a read-only connection, for scripts and handlers that run on your server. They cover the whole store: the catalog, customers and companies, carts and orders, payments, fulfillment, stock, promotions, sellers and settings, with their custom fields, external references, files and translations. Zod schemas such as `storePreferences` read settings with their types and defaults. IDs are the prefixed ones the API uses, amounts are strings, and values Rails encrypted are decrypted with the same keys. An app that replaced `Spree.customer_class` or `Spree.admin_user_class` can use its own customers and staff tables. The models are unstable: they follow the schema of the Spree release they ship with, so keep `@spree/server` on the same version as your Spree gems.
