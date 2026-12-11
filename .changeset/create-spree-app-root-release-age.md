---
"create-spree-app": patch
---

A new pnpm project gets a `pnpm-workspace.yaml` in its root that exempts `@spree/*` from pnpm's one-day wait for newly published versions. A project created on the day of a Spree release installs that release, and `spree upgrade` moves `@spree/cli` and `@spree/docs` with the server on the first day too. The dashboard apps already had the exemption.
