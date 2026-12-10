---
"@spree/core": patch
---

Added `isMoneyInput(raw, locale, currency?)`, which says whether typed text reads as an amount at all. It refuses malformed grouping such as `1,234,56`, and with a currency it accepts that currency's code or lettered symbol (`12,50 zł`). `normalizeMoneyInput` returns `""` for `"abc"`, the same as a cleared field, so a client that reads a blank amount as "remove this price" checks `isMoneyInput` first.

`normalizeMoneyInput` reads a lone comma as the decimal mark in a locale that neither groups nor decimals with it, so `3,80` under `de-CH` is `3.80` rather than `380`. A group separator followed by more or fewer than three digits is read as the decimal only up to the next mark, so `1'234,5` is no longer read as `1.2345`.
