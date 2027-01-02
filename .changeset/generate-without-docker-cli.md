---
"@spree/cli": patch
---

`spree generate` now works in an app that does not run in Docker. With `SPREE_CLI_RUNNER=direct` set, it runs the generator in the current directory. A deployed image still refuses it, because the files would be lost on the next deploy.
