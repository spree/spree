---
"@spree/cli": patch
---

`spree upgrade` reinstalls an admin app whose dependencies were installed by another pnpm version before it updates the `@spree/*` packages in it. Projects created before Spree 6.1 pin pnpm 11 in `apps/dashboard` and `apps/seller-dashboard` but were installed with the root's pnpm 10, and the upgrade stopped there with `ERR_PNPM_UNEXPECTED_STORE`, after the server had moved and before its migrations ran.

The question before the move onto the Spree base image no longer lists `server/Gemfile` among the files it replaces: only the Gemfile's Ruby line changes, and the question says so.
