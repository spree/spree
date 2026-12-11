---
"@spree/dashboard": patch
---

The prompt shown before settling a seller from the seller page now matches the store's payout provider. With the built-in provider it still says no money is sent and the payout must be marked paid. Settle stays disabled until the store's provider has loaded. With a provider that pays sellers, such as Stripe Connect, it says the payout covers what the provider can pay out now, goes to the seller's bank, and completes once the provider confirms it.
