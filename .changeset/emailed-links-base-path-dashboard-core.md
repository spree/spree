---
"@spree/dashboard-core": patch
---

Added `dashboardUrl(path)`, the absolute URL of a dashboard page, resolved against Vite's base path as the router is. The import-done email's link back to an import now uses it, so it keeps the base path of a dashboard served under a sub-path, such as `/dashboard/`.
