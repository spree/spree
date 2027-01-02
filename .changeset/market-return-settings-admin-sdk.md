---
"@spree/admin-sdk": patch
---

Markets have `return_window_days` and `withdrawal_period_days`, which `markets.create()` and `markets.update()` accept. `null` means no return limit, or no right to withdraw.
