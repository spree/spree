---
"@spree/core": minor
---

Added `toMinorUnits(amount, currency)` and `fromMinorUnits(units, currency)`, which convert between the API's decimal amount strings and integers in a currency's minor units (`"19.99"` and `1999` in USD) without a float. Both answer `null` for a value they cannot convert exactly.
