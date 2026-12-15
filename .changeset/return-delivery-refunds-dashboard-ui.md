---
"@spree/dashboard-ui": minor
---

`ReturnRefundDialog` offers the delivery charge beside the goods when `deliveryRefundableTotal` is positive, pre-filled with `deliveryAmount`, and passes `deliveryAmount` to `onSubmit`. Amounts are typed as text and read in the `locale` prop, so "4,99" reads as 4.99 in German.
