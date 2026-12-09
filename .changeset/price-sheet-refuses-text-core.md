---
"@spree/core": patch
---

Added `isMoneyInput(raw, locale)`, which says whether typed text reads as an amount at all. `normalizeMoneyInput` returns `""` for `"abc"`, the same as a cleared field, so a client that reads a blank amount as "remove this price" checks `isMoneyInput` first.
