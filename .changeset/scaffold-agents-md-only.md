---
"create-spree-app": patch
---

A new project no longer gets a `CLAUDE.md`. `AGENTS.md` is the only agent instruction file, so every coding agent follows the same instructions. Claude Code 2.1.281 and later reads it when a project has no `CLAUDE.md` (most sessions do from 2.1.277). On an older Claude Code, add a `CLAUDE.md` containing `@AGENTS.md` next to each `AGENTS.md`: the project root, `server/` and each app under `apps/`. The root `AGENTS.md` now points at `apps/storefront/AGENTS.md` for the storefront.
