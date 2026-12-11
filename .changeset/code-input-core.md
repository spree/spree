---
"@spree/core": minor
---

The money helpers that take a currency (`decimalPlaces`, `sumMoney`, `subtractMoney`, `multiplyMoney`, `formatMoney`, `percentOf` and `prorateMoney`) take a `CurrencyCode`. Passing a plain string still works, through a deprecated signature that is removed in 6.6.

Added `CodeInput<Code>`: a code from one of the lists, or any other string. It is the type for a code a caller passes in, so editors suggest the codes and a value read at run time is accepted as it is.
