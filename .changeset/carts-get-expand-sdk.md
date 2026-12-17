---
"@spree/sdk": patch
---

`carts.get()` takes `params` as its second argument, as other reads do, so a cart can be fetched with `expand` and `fields`. Pass `{ expand: ['custom_fields'] }` for the values the shopper filled in, which a cart leaves out unless expanded. Request options move to the third argument: `carts.get(id, { spreeToken })` becomes `carts.get(id, {}, { spreeToken })`.
