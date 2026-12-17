---
"@spree/admin-sdk": minor
---

`optionTypes.optionValues.create()` adds one value to an option type without replacing its list, so values added since the list was loaded are kept. Option types and values return who added them in `created_by_id` and `created_by_type`, and the actor with `expand: ['created_by']`. `ActorKind` gains `seller`. The store has a `seller_option_additions` setting, and `optionTypes.list()` filters with `with_seller_additions`.
