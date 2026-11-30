---
"@spree/admin-sdk": minor
---

Line item custom fields that shoppers fill in. `LineItemUpdateParams` takes `custom_fields` (`[{ custom_field_definition_id, value }]`), so staff can correct what a shopper wrote on a line; a blank value removes one. Product type custom field rows gain `resource_type`, `product` or `line_item`, for the fields customers fill in when buying the type's products. A cart's `requirements` entries gain the optional `line_item_id`. The email `EmailLineItem` gains `custom_fields`, what the shopper wrote on that item, for order email templates.
