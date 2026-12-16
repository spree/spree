---
"@spree/admin-sdk": minor
---

Added saved-card linking. `client.paymentMethods.linkSavedCards(id)` starts linking customers to the cards saved at a payment method's provider account and answers the run, and `client.paymentMethods.savedCardSyncs.list()` and `.get()` read its progress and report. `PaymentMethod` gains `supports_saved_card_linking` and `supports_saved_card_verification`, and `imports.create` takes `payment_method_id` for the new `saved_cards` import type.
