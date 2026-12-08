---
"@spree/core": minor
---

Added `getCustomField(record, key)`, which finds one of a record's custom fields by its key, from the record or from its `custom_fields` list. A full key (`properties.material`) names one field; a key without a namespace (`brand`) matches that key in any namespace and prefers `custom`, the dashboard's default. It returns `undefined` when the record has no such field or its custom fields were not expanded.
