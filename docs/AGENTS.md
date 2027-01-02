# Documentation site (Mintlify)

These rules apply to the pages under `docs/`, not to `docs/plans/`.

- Don't touch `docs/v5/` — Spree 5 docs are frozen. Every page there opens with a notice that links to its Spree 6 replacement: keep it.
- API v2 is archived. Its only page is `docs/api-reference/v2/introduction.mdx`, which links to the `legacy-v2-*.yaml` specs on GitHub; `.mintignore` keeps those specs off the site and out of search and the docs MCP server. Don't add API v2 pages or put the specs back in the navigation: old `/api-reference/storefront/*` and `/api-reference/platform/*` URLs redirect to the Store API and Admin API.
- `docs/v5/` holds only the sections that differ in Spree 5. The v5.x navigation in `docs.json` links to the current page for everything else, so don't add a Spree 5 copy of a current page. Upgrade guides up to 5.6 stay in `docs/v5/developer/upgrades/` (their old unprefixed URLs redirect there), and both navigations link to them.
- Architectural changes and new models are documented in `docs/developer/`. Fit new material into existing pages before adding one; a new page links to its related pages.
- Show API usage through the SDK and cURL in a `<Tabs>` component; prefer the API to exposing Ruby internals.
- Ruby snippets name their file path relative to `server/` (the default app created by `create-spree-app`).
- **Mention Ruby and Rails only where the reader can't do without them**, such as backend code samples and version requirements. Say "Spree app", "console" and "task", not "Rails app", "Rails console" and "rake task".
- **Every command goes through the `spree` CLI.** Never show `bin/rails`, `rake` or `bundle` on their own, and never add a "Without CLI" tab or sentence.
  - Use the CLI command when there is one: `spree task`, `spree generate`, `spree migrate`, `spree upgrade`, `spree console`, `spree test`, `spree add`.
  - Anything else runs through `spree exec`, such as `spree exec bin/rails db:system:change` or `spree exec bundle install`. This includes tasks outside the `spree:` namespace, because `spree task` adds that prefix.
  - Options go after the task name (`spree task upgrade:example DRY_RUN=1`). A variable set before `spree` does not reach the container.
  - Apps without Docker, and deployed images, use the same CLI with `SPREE_CLI_RUNNER=direct`. Link to `/developer/cli/installation#apps-that-dont-run-in-docker` instead of showing native commands.
  - Exceptions: commands run inside an extension's own directory or in Spree's engines (`bundle exec rake test_app`), the contents of a Dockerfile, and the start command of a service (`bundle exec sidekiq`).
- `docs/api-reference/*.yaml` are generated from the API's integration specs — never edit them by hand.
- Explain what a feature does, why it exists and how to use it, not how it works internally.
- `docs/skill.md` is the hand-written skill file Mintlify serves at `/docs/skill.md`; it replaces the one Mintlify generated, which invented commands and payloads. Every command, endpoint and payload in it must appear in a docs page, so update it when those change.
