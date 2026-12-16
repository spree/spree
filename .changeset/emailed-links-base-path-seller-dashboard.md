---
"@spree/seller-dashboard": patch
---

Fixed the password reset email linking outside the seller panel when it is served under a sub-path, such as `/sellers/`. The forgot password screen now asks for a link that keeps the base path, so the email opens the reset page instead of a 404.
