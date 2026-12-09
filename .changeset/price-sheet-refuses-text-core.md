---
"@spree/core": patch
---

Added `isMoneyInput(raw, locale, currency?)`, which says whether typed text reads as an amount at all. It refuses malformed grouping such as `1,234,56`, and with a currency it accepts that currency's code or lettered symbol (`12,50 zł`). `normalizeMoneyInput` returns `""` for `"abc"`, the same as a cleared field, so a client that reads a blank amount as "remove this price" checks `isMoneyInput` first.
