---
"@spree/admin-sdk": patch
---

`orderChanges.create()` and `orderChanges.preview()` take the actions `add_fee`, `update_fee` and `remove_fee`, with the new fields `fee_id`, `fee_kind` and `fulfillment_id`. An order change's actions return `fee_id` and `fee_kind`. On a placed order, `orders.fees.create()`, `update()` and `delete()` are now recorded as order changes: they answer as before, but are refused while another change to the order is open, or once it is canceled. A `remove_discount` action returns the `amount` of the discount it removed.
