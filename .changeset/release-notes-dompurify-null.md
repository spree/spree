---
"@spree/dashboard": patch
---

The dashboard now type-checks against DOMPurify 3.5, which made sanitized release notes nullable. Projects scaffolded with `create-spree-app` failed `tsc` once DOMPurify 3.5.1 became installable.
