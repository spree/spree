---
"@spree/cli": minor
---

The CLI runs its operations commands inside a deployed image. When `SPREE_CLI_RUNNER=direct` is set, `spree migrate`, `migrate:status`, `migrate:rollback`, `task`, `upgrade`, `console`, `seed` and `exec` run in the current environment instead of through Docker Compose, and need no `docker-compose.yml`. There, `spree upgrade` runs only the post-deploy upgrade steps (with the same `--plan`, `--step` and `--to` flags) and `spree migrate` applies the migrations already in the app without copying any from the gems. Every other command stops and says it belongs on the developer's machine.
