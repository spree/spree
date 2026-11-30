---
"@spree/dashboard": minor
---

The email template editor offers `order.custom_fields` and `order_group.custom_fields` among the variables of the order and order group confirmations. With `spree_emails` 6.1, the default order confirmation, cancellation, order group confirmation and new order notifications print the order's storefront-visible custom fields, such as a delivery date filled in at checkout. A store that customized one of these templates, or the shared order summary partial, keeps its own version and sees the editor's notice that Spree updated the default; compare and merge the change from there. The new `spree/shared/custom_fields` partial is editable like the other shared partials.
