---
"@spree/dashboard-core": patch
---

`countryCodeSchema`, `currencyCodeSchema` and `localeCodeSchema` now accept only codes on Spree's lists, not every code of the right shape, so a form shows the error before the server rejects the code.
