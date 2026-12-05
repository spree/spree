---
"@spree/dashboard": minor
---

An order's payments are a list that shows what each one was paid with: the card brand's mark and last digits, a wallet, or another way to pay such as Klarna, PayPal or iDEAL. A refused payment shows the gateway's latest reason in the list. Opening a payment shows one sheet with its source, every refusal, the card checks, captures and refunds with their transaction IDs, metadata, and the capture and void actions; the separate details dialog and metadata sheet are gone. A captured payment can be refunded from its sheet without a return: the amount starts at what is left to refund, and the reason can be picked from the store's list or typed in, which adds it to that list. A customer's page lists their saved payment methods after their addresses: each card with its brand, last digits, wallet and expiry, marking the default and any expired card, and other saved ways to pay such as a PayPal account.
