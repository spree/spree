---
"@spree/cli": minor
---

`spree eject` now copies your data into the new development database, so the admin account, products, settings and API keys are still there afterwards. It used to start an empty database. Pass `--fresh` to skip the copy and start empty. A development database left by an earlier eject is always kept. A project whose prebuilt image is on a newer Spree than `server/` is not copied: the command stops and names `--fresh`.
