---
"@spree/dashboard-core": minor
---

The variant panel has a new Cost section with **Cost per item** and its **Currency**, and Bulk edit has a Cost per item column. Reports read this cost for cost of goods, gross profit and gross margin, and until now it could only be set through the Admin API. `VariantsCard` takes `currencies` and `defaultCurrency` for panels with no store context, as `PricesCard` does.
