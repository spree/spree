# Documentation site (Mintlify)

These rules apply to the pages under `docs/`, not to `docs/plans/`.

- Don't touch `docs/v5/` — Spree 5 docs are frozen. Every page there opens with a notice that links to its Spree 6 replacement: keep it.
- API v2 is archived. Its only page is `docs/api-reference/v2/introduction.mdx`, which links to the `legacy-v2-*.yaml` specs on GitHub; `.mintignore` keeps those specs off the site and out of search and the docs MCP server. Don't add API v2 pages or put the specs back in the navigation: old `/api-reference/storefront/*` and `/api-reference/platform/*` URLs redirect to the Store API and Admin API.
- `docs/v5/` holds only the sections that differ in Spree 5. The v5.x navigation in `docs.json` links to the current page for everything else, so don't add a Spree 5 copy of a current page. Upgrade guides up to 5.6 stay in `docs/v5/developer/upgrades/` (their old unprefixed URLs redirect there), and both navigations link to them.
- Architectural changes and new models are documented in `docs/developer/`. Fit new material into existing pages before adding one; a new page links to its related pages.
- Show API usage through the SDK and cURL in a `<Tabs>` component; prefer the API to exposing Ruby internals.
- Ruby snippets name their file path starting with `server/`, the app directory `create-spree-app` always creates (`server/config/initializers/spree.rb`).
- Rails commands and rake tasks are shown through the `spree` CLI, with a "Spree CLI / Without CLI" `<Tabs>` pair.
- `docs/api-reference/*.yaml` are generated from the API's integration specs — never edit them by hand.
- Explain what a feature does, why it exists and how to use it, not how it works internally.
- `docs/skill.md` is the hand-written skill file Mintlify serves at `/docs/skill.md`; it replaces the one Mintlify generated, which invented commands and payloads. Every command, endpoint and payload in it must appear in a docs page, so update it when those change.
