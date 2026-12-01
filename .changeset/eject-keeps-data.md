---
"@spree/cli": minor
---

`spree eject` can now bring your data into the new development database, so the admin account, products, settings and API keys are still there afterwards. It used to start an empty database. It asks whether to copy your current data or start from scratch; `--copy-data` and `--fresh` answer up front, and with no terminal to ask in it copies. A development database left by an earlier eject is always kept. A project whose prebuilt image is on a newer Spree than `server/` is not copied: the command stops and names `--fresh`.
