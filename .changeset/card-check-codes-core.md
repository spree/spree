---
"@spree/core": minor
---

Added the card check code tables: what each address (AVS) and security code (CVV) result a gateway reports means, with `avsCodeParts`, `cvvCodeOutcome` and `normalizeCardCheckCode` to read one. The dashboard's payment sheet now uses them, so any client can explain a payment's checks the same way.
