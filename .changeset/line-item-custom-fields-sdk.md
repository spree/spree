---
"@spree/sdk": minor
---

Shoppers can fill in custom fields per item, such as an engraving. `client.products.get(id, { expand: ['line_item_fields'] })` lists the fields a product's items take, with their type, label and rules; `validations.required` says whether this product requires one. Send the values by `full_key` in `custom_fields` on `AddLineItemParams`, `UpdateLineItemParams` and each entry of `items` on `CreateCartParams` and `UpdateCartParams`, and read them back with `expand: ['items.custom_fields']`. Items whose values differ are separate lines. A required field an item lacks is listed in the cart's `requirements` with the code `custom_field_required` and the new optional `line_item_id`. Order and order group webhook payloads carry each item's `custom_fields` too.
