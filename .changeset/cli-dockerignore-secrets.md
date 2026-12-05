---
"@spree/cli": patch
---

The root `.dockerignore` that `spree build --production` writes for a project now also leaves out the root `.env` files, `config/master.key` and `config/credentials/*.key`, so secrets stay out of the build context. An existing `.dockerignore` is never rewritten: add `.env*`, `server/config/master.key` and `server/config/credentials/*.key` to yours.
