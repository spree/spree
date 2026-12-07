---
"@spree/dashboard": patch
---

The payment sheet now explains its card checks in plain words instead of the gateway's raw code: what the security code result means, whether the street address and the postal code each matched, why a check was not run, and what to do before shipping when a check did not pass or could not be run. The raw code stays alongside, in small print, for taking it up with the provider.
