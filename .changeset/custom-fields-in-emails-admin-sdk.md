---
"@spree/admin-sdk": minor
---

`EmailOrder` and `EmailOrderGroup` gain `custom_fields`, a list of `EmailCustomField` (`key`, `label`, `field_type`, `value` and `display_value`): the order's storefront-visible custom fields, which order email templates now receive. A boolean custom field's `display_value` now reads Yes or No in the request's language rather than `true` or `false`, in every API.
