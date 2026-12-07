---
"@spree/dashboard": patch
---

A capture, void, refund or order completion that the payment gateway refuses now refreshes the order, so the failed payment shows without reloading the page. Capture and void from the order's payments list say why they were refused.
