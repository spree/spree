---
"@spree/cli": patch
---

The root `.dockerignore` that `spree build --production` writes for a project now also leaves out the root `.env*` files, and `config/master.key` and `config/credentials/*.key` under `server/` and `backend/`, so secrets stay out of the build context. An existing `.dockerignore` is never rewritten: add `.env*`, `server/.env*`, `server/config/master.key` and `server/config/credentials/*.key` to yours. A project that still has a `backend/` directory adds the same three `backend/` lines.
