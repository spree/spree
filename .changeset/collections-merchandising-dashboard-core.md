---
"@spree/dashboard-core": minor
---

The product form's channel publications field is now `publications`, the name the Admin API uses for products, categories and collections alike. `productFormSchema`, the form defaults and `PanelProduct` no longer carry `product_publications`; a plugin that reads or writes that form field must use the new name.
