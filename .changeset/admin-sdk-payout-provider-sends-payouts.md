---
"@spree/admin-sdk": patch
---

`StorePayoutProvider`, returned by `client.payoutProviders.list`, now has `sends_payouts`. It is `true` when settling a seller sends the money to their bank through the provider, as Stripe Connect does, and `false` when the operator pays by bank and marks the payout paid. `client.sellers.balances` now also returns `meta.payout_provider`, the provider that pays the seller, typed as `SellerBalancesResponse`. `client.sellers.settle` takes an optional `payout_provider`, the provider the operator confirmed; settling is then refused with a 409 when the store has switched provider since. `client.sellers.settle(id, options)` keeps working. The `amount` of `client.orders.invoices.generate` is now described as the amount a credit note credits on the invoice, not money given back, and as defaulting to what is left to credit rather than the order's total.
