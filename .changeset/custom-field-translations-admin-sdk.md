---
"@spree/admin-sdk": minor
---

Added `client.customFieldDefinitions.translations.get(id)`, which returns a custom field definition's label in every locale, with each choice of a choice field under `children`. Custom fields are translated through `client.translations.batch(...)` with the resource types `custom_field_definition`, `custom_field_choice` and `custom_field` (short text, long text and rich text values). A record's translations (`client.products.translations.get(id)` and the others) now list the text custom fields shoppers see on it under `children`, and a `TranslatableField` carries an optional `label` naming the row. The Admin API returns a custom field's label, choices and value in the store's default language whatever `locale` a request carries, since that is the text a plain update writes.
