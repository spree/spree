---
"@spree/core": patch
---

Fixed `normalizeMoneyInput` reading `19,99` as `1999` in locales that write their own decimal mark, such as Persian (`fa`).
