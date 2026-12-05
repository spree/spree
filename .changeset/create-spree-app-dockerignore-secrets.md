---
"create-spree-app": patch
---

New projects get a root `.dockerignore` that also leaves out the root `.env` files, `server/config/master.key` and `server/config/credentials/*.key`, so secrets stay out of the image build context.
