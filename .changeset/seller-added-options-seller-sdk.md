---
"@spree/seller-sdk": minor
---

`optionTypes.create()` and `optionTypes.optionValues.create()` add an option type or value to the marketplace's shared list, when its `seller_option_additions` setting allows it. A name that already exists answers that record, unchanged. `me.get()` returns the setting on `store.seller_option_additions`.
