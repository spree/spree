---
"@spree/dashboard": patch
---

The prompt shown before settling a seller from the seller page now matches the store's payout provider. With the built-in provider it still says no money is sent and the payout must be marked paid. With a provider that pays sellers, such as Stripe Connect, it says the money goes to the seller's bank and the payout completes once the provider confirms it.
