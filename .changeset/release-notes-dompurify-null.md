---
"@spree/dashboard": patch
---

The dashboard now type checks against DOMPurify 3.5.1, which can return no content when it cannot parse release notes. New projects created with `create-spree-app` install that version and failed `tsc` without this.
