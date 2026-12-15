---
"@spree/dashboard-core": patch
---

`dashboardUrl(path)` keeps the base path when it is written without the trailing slash, such as `VITE_BASE_PATH=/dashboard`. Vite passes that base through as written, and the emailed links lost the sub-path again.
