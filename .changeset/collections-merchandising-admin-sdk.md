---
"@spree/admin-sdk": minor
---

Added `categories.publications`, `collections.publications`, `products.publications` and `collections.exclusions`, and `collections.products.list` rows say whether the rules matched them or they were hand-picked (`membership_source`). Categories and collections are published per channel with an optional schedule; hiding a category hides its subcategories, and a category publication names the parent that hides it (`hidden_by_ancestor_id`). `channels.addCategories`, `removeCategories`, `addCollections` and `removeCollections` publish them on a channel in bulk. Collections mix rule-matched and hand-picked products, can exclude products, and take seven new rule types: category, product type, price, in stock, title, seller and custom field. A price or sale rule names its currency in `preferences.currency`. On products the `publications` field replaces `product_publications`, which keeps working until Spree 6.6.
