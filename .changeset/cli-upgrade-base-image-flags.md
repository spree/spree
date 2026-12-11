---
"@spree/cli": patch
---

Without a terminal and without `--yes`, `spree upgrade` now stops with an error that says how to run it again. It used to end at its first question with nothing done and exit code 0, which a script or a coding agent read as success.
