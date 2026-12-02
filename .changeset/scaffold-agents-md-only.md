---
"create-spree-app": patch
---

A new project no longer gets a `CLAUDE.md`. `AGENTS.md` is the only agent instruction file: Claude Code 2.1.277 and later reads it when a project has no `CLAUDE.md`, so every coding agent follows the same instructions. On an older Claude Code, add a `CLAUDE.md` containing `@AGENTS.md`. The root `AGENTS.md` now points at `apps/storefront/AGENTS.md` for the storefront.
