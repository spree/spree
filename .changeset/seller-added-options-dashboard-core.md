---
"@spree/dashboard-core": minor
---

The variants builder adds option values through `optionTypes.optionValues.create` on the panel's client, so it never sends a type's whole value list, and selects the record the server returns. It sends a name only when one is typed, loads the option types a product already uses even past the first page, and marks options a seller added. `VariantsCard` takes `canAddOptionTypes` and `canAddOptionValues`. `optionTypes.update` on the panel client and `useUpdateOptionType` are deprecated.
