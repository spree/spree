---
"@spree/dashboard": patch
---

The prompt shown before settling a seller from the seller page now matches the store's payout provider. With the built-in provider it still says no money is sent and the payout must be marked paid. With a provider that pays sellers, such as Stripe Connect, it says the payout covers what the provider can pay out now, goes to the seller's bank, and completes once the provider confirms it. The provider comes with the seller's balances, so staff who settle payouts need no access to settings to see it, and saving a new provider in settings updates the prompt straight away. If the provider changes while the prompt is open, settling is refused and the prompt describes the new provider next time. A refused settlement now shows one error message instead of two.
