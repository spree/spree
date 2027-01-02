# Spree Commerce — Development Rules

Area rules live next to the code and load when you work there: `spree/AGENTS.md` (Ruby gems, APIs, RSpec), `packages/AGENTS.md` (TypeScript packages, dashboards, Playwright) and `docs/AGENTS.md` (documentation site). Anything not covered follows standard Ruby on Rails 8.1 and React / TanStack / Vite practice — these files only record what this codebase does differently or what has bitten us before.

## Plans

Feature plans live in `docs/plans/`, written from `docs/plans/_template.md` — never anywhere else. Before a significant architectural change, check existing plans for conflicts, including their "Constraints on Current Work" sections, which apply even when you aren't implementing that plan. Use `/create-plan`, `/update-plan`, and `/implement-plan <plan>` to deliver one end to end.

- **One plan, one Linear issue and one GitHub issue.** No sub-issues, and none per step, agent or subagent.
- **Merging moves the Linear issue to QA; a person closes both issues after testing.** The last pull request says `Fixes V-1234`, any earlier one `Part of V-1234`, and all of them `Part of #1234` for the GitHub issue.
- **The pull request that builds the work updates the plan**, including its status. Never open a follow-up pull request for that.

## Monorepo structure

| Directory | Contents |
| --- | --- |
| `spree/core` | `spree_core` — models, workflows, services, business logic |
| `spree/api` | `spree_api` — Store, Admin and Seller REST APIs (v3) |
| `spree/emails` | `spree_emails` (optional) — transactional emails; the default for installations without a storefront that sends its own |
| `spree/dashboard` | `spree_dashboard` (optional) — serves a built dashboard at `/dashboard` and seller panel at `/sellers` from the Rails node |
| `spree/mcp` | `spree_mcp` — the back-office MCP server (Admin API rules) |
| `spree/opentelemetry` | `spree_opentelemetry` — distributed tracing |
| `spree/providers/*` | Provider gems with flat names: `spree_avalara` (tax), `spree_stripe_tax` (tax quotes), `spree_easypost` (rates, labels), `spree_meilisearch` (product search), `spree_stripe` (payments) |
| `packages/dashboard` | `@spree/dashboard` — React admin SPA: routes, schemas, resource hooks, locales |
| `packages/dashboard-core` | `@spree/dashboard-core` — framework and plugin API: registries, providers, shared hooks and components, admin SDK client |
| `packages/dashboard-ui` | `@spree/dashboard-ui` — design system (shadcn on Base UI); source-only, headless |
| `packages/seller-dashboard` | `@spree/seller-dashboard` — seller panel for marketplaces |
| `packages/dashboard-starter`, `packages/seller-dashboard-starter` | Thin host apps; canonical source of the public starter template repos and the in-repo test of the plugin pipeline |
| `packages/dashboard-plugin-example` | Reference dashboard plugin used by the plugin docs |
| `packages/sdk`, `admin-sdk`, `seller-sdk` | TypeScript clients for the Store, Admin and Seller APIs |
| `packages/mcp` | `@spree/mcp` — the store MCP server for shoppers' agents (UCP, Store API, server-side publishable key), which the storefront mounts at `/mcp` |
| `packages/server` | `@spree/server` — server-only TypeScript; `@spree/server/db` holds Drizzle models of Spree's tables and a read-only connection |
| `packages/core` | `@spree/core` — universal TypeScript with no HTTP: code lists, enums, money helpers, filter vocabulary |
| `packages/sdk-core` | Private shared HTTP, retry and error layer for the SDKs |
| `packages/cli`, `packages/create-spree-app` | `@spree/cli` and project scaffolding |
| `packages/docs` | `@spree/docs` — offline docs package for AI agents |
| `docs/` | Mintlify site deployed to spreecommerce.org/docs |
| `server/`, `storefront/` | Gitignored per-worktree clones of `spree/spree-starter` and `spree/storefront` |

## Development environment

Work happens in git worktrees managed by [worktrunk](https://worktrunk.dev) (`wt`). Each one gets its own `server/` (monorepo gems loaded as path gems), its own Postgres database copied from a seeded template, and stable https URLs through portless. The main checkout is for integration, not for running servers. Don't use the Docker-based `pnpm server:*` commands in worktrees.

```bash
wt switch -c feature-x   # new worktree + provisioned environment
pnpm wt:dev              # Rails → https://feature-x.spree.localhost
pnpm wt:dashboard        # admin → https://admin.feature-x.spree.localhost
pnpm wt:seller           # seller panel → https://sellers.feature-x.spree.localhost
pnpm wt:storefront       # Next.js storefront → https://store.feature-x.spree.localhost
pnpm wt:e2e [spec...]    # Playwright against this worktree
pnpm wt:template         # rebuild the template DB after schema-changing pulls
pnpm wt:update-main      # after the merge: pull main in the main checkout, rebuild the template DB if needed
pnpm wt:cleanup          # after the merge: stop servers, remove databases, worktree and branches
```

- Logins: admin `spree@example.com` / `spree123`; seller `seller@example.com` / `spree123` after `cd server && bin/rails spree:sellers:sample_data`.
- A new gem migration needs `cd server && bin/rails spree:install:migrations db:migrate`. Never rebuild the template from a branch with unmerged migrations: it breaks every new worktree. Ruby under `app/` reloads per request; changes under a gem's `lib/` need a server restart.
- Emails land in Mailpit at <http://localhost:8025>.
- `storefront/` keeps its own `.git` — commit and push from inside it before `wt remove`. Never commit its `pnpm-lock.yaml` (it points at this worktree's SDK). Re-run `pnpm wt:storefront` to pick up SDK or serializer changes.
- **Never stop dev servers that are already running** unless they are broken, or `/cleanup` is removing their worktree.
- **When a pull request has merged, run `pnpm wt:update-main`** without being asked, even when work is left.
- **When the pull request has merged and nothing is left to do, run `/cleanup`** without being asked. Its "When to run it unasked" section lists what counts as left to do.
- **Cloud sessions** (`CLAUDE_CODE_REMOTE=true`) have no worktrees or portless: start servers with `scripts/cloud/start.sh [rails|dashboard|seller|all]` and check UI changes with `node scripts/cloud/screenshot.mjs <url> <out.png> --login`.

## Scripts

New repository tooling is written in TypeScript: `scripts/**/*.mts`, run by Node directly (22.18 or later) with no build step. Scripts that must work before `pnpm install` import only Node's own modules. Tests sit beside them as `*.test.mts`; run `pnpm check:scripts` after a change.

## General rules

- Write to humans in plain, precise English — no jargon or abbreviations, short sentences, lists over walls of text.
- Comment only non-obvious code. No comments on removed code, framework-native calls, shapes or serializers. Docs explain what and why, never internal how.
- Reuse before you add: search for an existing helper, component or concern first. Fewer lines is the goal.
- Assume hostile input: validate, scope every lookup to the tenant, never trust client-supplied types or ids.
- The admin dashboard is the reference implementation. Seller panel features reuse its code by moving shared pieces into `dashboard-core` / `dashboard-ui`.
- **Every dashboard change is also made in the seller panel, in the same pull request**, so the two stay in sync. When the seller panel cannot have it (the page does not exist there, or the Seller API withholds the data on purpose), say so in the pull request.
- **Every change checks the documentation, and updates it in the same pull request.** Search `docs/developer/`, `docs/user/`, `docs/integrations/`, the written pages in `docs/api-reference/` and `docs/skill.md` for each name, option, command, endpoint, default or behaviour you added, changed or removed. Correct what no longer matches, and document what is new. Leave `docs/v5/` alone, and never edit the generated `docs/api-reference/*.yaml` by hand; `docs/AGENTS.md` has the rules for the pages, and `packages/AGENTS.md` those for dashboard guides and pictures.
- **Then check the agent skills** in [`spree/agent-skills`](https://github.com/spree/agent-skills) the same way. When one is now wrong, or lacks something an agent needs for the change, open a pull request there, and link the two. It merges after the Spree one, except in a release, where `/release` merges and tags the skills first.
- When the documentation or the skills need no change, say so in the pull request.

## API contract (applies to Ruby, SDKs and dashboards alike)

- **Prefixed IDs** (`prod_86Rf07xd4z`) in every request, response and event payload — never raw integer ids. IDs are strings; never cast them to integers.
- **No Ruby class names on the wire** — not in requests, responses, filters, webhooks, permission subjects, SDK types or docs. Use the short `api_type` name (`Spree::PriceRules::VolumeRule` → `volume_rule`). Details in `spree/AGENTS.md`.
- **Read and write names match.** A field a serializer exposes is accepted under the same name on write; legacy column names are bridged on the model, never by the client.
- **Deprecate, never remove.** Store, Admin and Seller APIs are stable contracts: a renamed field or webhook event name keeps working, marked `deprecated:`, for five minor releases (deprecated in 6.0, removed in 6.5), and the upgrade guide names its replacement. Ruby renames keep the old name working for three minor releases (deprecated in 6.0, removed in 6.3) with a deprecation warning, and legacy tables and columns kept for an upgrade task are dropped on the same schedule. Name the removal release in the message (`Removed in 6.5.`).
- **Codes use their code-list type, never a bare `string`.** A country, currency or locale code the API returns is typed `CountryCode`, `CurrencyCode` or `LocaleCode` from `@spree/core` wherever it appears. A serializer gets that from `enum_type_name:`. A type written by hand needs it too: the response type of an endpoint that renders its own JSON, request types generated from the API, and dashboard props and hooks. A code a caller passes to an SDK or to `@spree/core` (the `locale`, `currency` and `country` request options, a money helper's currency) is typed `CodeInput<…>`: it suggests the codes and accepts any string, because storefronts read these values from URLs and cookies. A function that takes one keeps a typed signature and a second one for `string`, marked `@deprecated`.
- **Money is never a float**, in Ruby or TypeScript (`docs/plans/6.0-money-correctness.md`).
- **One store per installation.** Store-owned data belongs to a store; cross-store sharing is gone.

## Git

- Never commit to `main`. Branches start with `feat/`, `fix/` or `chore/`; bug-fix commits start with `Fix: `.
- Titles use plain verbs (Added, Removed, Fixed, Changed). Bodies are three or four sentences on what and why.
- No co-author or "generated with" trailers.
- Open every pull request with `/open-pr` (code review, security review, open, monitor). A hook blocks a bare `gh pr create` until both reviews have run on `HEAD`.
- Pull request descriptions are public: no credentials, personal data or local URLs. Keep them short; bullets for larger changes.
- Fix every real finding a reviewer reports — person or bot — in the same pull request, including bugs the change did not introduce. "It predates this change" and "it belongs in a follow-up" are not reasons to leave one. Skip a finding only when it is wrong, and say why on its thread.
- Cut releases with `/release <version>` (audit, version bump, release notes, pull request, then tags, GitHub release, and the spree-starter and storefront bumps). A patch or minor release publishes itself when its pull request merges (`release-on-merge.yml`); a major or prerelease prints the tag commands for a human.

## Testing

Many sessions share this machine. Every Ruby test run goes through `scripts/test/` — **never a bare `parallel_rspec`** (a hook blocks it):

```bash
pnpm test:changed                     # specs covering this branch's changes — run before pushing
pnpm test:changed -- --list           # what would run, and which changes have no spec
pnpm test:rspec core spec/models/spree/state_spec.rb:7   # targeted run in one engine
pnpm test:rspec api                   # a full engine suite (queued machine-wide)
pnpm test:typescript-models           # the @spree/server/db models against records Rails builds
```

Run `pnpm test:changed` before every push, and for changes under `packages/` the `pnpm turbo` tasks it prints. Claude's commit gate refuses a push until `test:changed` has passed on the files in that commit (Markdown-only changes excepted). The full suite is CI's job: push and watch `gh pr checks --watch`. Run a full suite locally only to reproduce a CI failure, or when a change touches everything (a fixture, a migration, `Spree::Base`). Engines: `core`, `api`, `emails`, `dashboard`, `opentelemetry`, `avalara`, `stripe_tax`, `easypost`, `meilisearch`, `stripe`.

CI runs the Ruby suites on PostgreSQL. MySQL runs nightly against `main`, and on a pull request only when it adds a migration or cuts a release. To check any other branch on MySQL: `gh workflow run backend-mysql.yml --ref <branch>`.

Every major behaviour change a merchant or seller can see — including a backend-only validation or status rule — ships with a Playwright spec (see `packages/AGENTS.md`).
