---
"@spree/dashboard": minor
---

A failed payment on an order now says why it failed in plain words, such as "Insufficient funds", instead of the payment provider's message. The payment's details give that reason with a sentence on what happened and what to do about it, then each message the provider gave under a header naming the provider, beside the provider's own code for it under "Code".
