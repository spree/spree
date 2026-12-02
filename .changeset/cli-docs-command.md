---
"@spree/cli": minor
---

Added `spree docs`, which searches the Spree docs a project installs with `@spree/docs`, offline. With no words it prints where the docs are, their sections and the online entry points; with words it prints the best matching pages, title and heading matches first. `--json` prints the results as JSON, and `--limit` caps them. `spree api-key list` and `spree auth list` also take `--json`; neither prints more than the first 12 characters of a secret key.
