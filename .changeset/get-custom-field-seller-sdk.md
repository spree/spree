---
"@spree/seller-sdk": minor
---

Added the `getCustomField(record, key)` helper, so reading one custom field no longer needs a hand-written search of `custom_fields`: `getCustomField(product, 'brand')?.display_value`. A full key (`properties.material`) names one field; a key without a namespace (`brand`) matches that key in any namespace and prefers `custom`. It returns `undefined` when the record has no such field or `custom_fields` was not in `expand`.
