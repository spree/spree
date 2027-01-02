---
"@spree/core": patch
---

Fixed `isMoneyInput` refusing, and `normalizeMoneyInput` blanking, amounts typed in other scripts' digits, such as the full-width `１９．９９` a Japanese input method can type or the Arabic `١٩٫٩٩`.
