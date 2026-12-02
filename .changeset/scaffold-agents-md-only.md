---
"create-spree-app": patch
---

A new project no longer gets a `CLAUDE.md`. `AGENTS.md` is the only agent instruction file: Claude Code reads it when a project has no `CLAUDE.md`, so every coding agent follows the same instructions. The root `AGENTS.md` now points at `apps/storefront/AGENTS.md` for the storefront.
