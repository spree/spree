# create-spree-app

## 2.6.0

### Minor Changes

- [#15482](https://github.com/spree/spree/pull/15482) [`0c45aeb`](https://github.com/spree/spree/commit/0c45aeb88891179187f6f004821a6ebc85fde6d1) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - New projects pin pnpm 12 (`packageManager: "pnpm@12.26.0+sha512.…"`, with the tarball hash Corepack verifies), and pnpm no longer has to be installed to get a pnpm project:
  
  - pnpm is now the default package manager whenever the command isn't run by Yarn. If `pnpm` is installed, or it started the command, the scaffold uses it, and any recent pnpm switches itself to the pinned release.
  - If pnpm isn't installed (Node.js 25 and newer ship no Corepack), the scaffold runs the pinned release as `npx pnpm@12.26.0` instead of falling back to npm. Nothing is installed globally and PATH isn't changed. The next steps it prints use the same command, and at the end it suggests one way to install pnpm for good (`npx get-pnpm`, or the standalone `curl -fsSL https://get.pnpm.io/install.sh | sh -`).
  - The generated README lists pnpm as an optional prerequisite and gives the `npx pnpm@<version>` fallback, so the project also works for teammates who don't have pnpm.
  
  `--use-npm` still creates an npm project.

### Patch Changes

- [#15400](https://github.com/spree/spree/pull/15400) [`abc64cd`](https://github.com/spree/spree/commit/abc64cde2013a1ba476d920eeba06db1db78f600) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The `AGENTS.md` of a new project tells agents that `spree docs <words>` searches the local Spree docs for the installed version.

- [#15562](https://github.com/spree/spree/pull/15562) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - New projects require `@spree/cli` 3.9.0 or newer. That is the first release that runs a project on the Spree base image, which new projects now are, and the first with `spree docs`, which their `AGENTS.md` names.

- [#15445](https://github.com/spree/spree/pull/15445) [`74fed8d`](https://github.com/spree/spree/commit/74fed8dd3483b9de579987c3bbaeedae3c7ad8fc) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - New projects get a root `.dockerignore` that also leaves out the root `.env` files, `server/config/master.key` and `server/config/credentials/*.key`, so secrets stay out of the image build context.

- [#15562](https://github.com/spree/spree/pull/15562) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The README of a new project links the CLI's installation page and its command reference, which replaced the old CLI quickstart page.

- [#15562](https://github.com/spree/spree/pull/15562) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - A new pnpm project gets a `pnpm-workspace.yaml` in its root that exempts `@spree/*` from pnpm's one-day wait for newly published versions. A project created on the day of a Spree release installs that release, and `spree upgrade` moves `@spree/cli` and `@spree/docs` with the server on the first day too. The dashboard apps already had the exemption.

- [#15364](https://github.com/spree/spree/pull/15364) [`69aa993`](https://github.com/spree/spree/commit/69aa993bec850d390eb2b565efc1ece403d2fc5d) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The `AGENTS.md` of a new project lists the Spree changelog that `@spree/docs` now ships at `node_modules/@spree/docs/dist/CHANGELOG.md`, so an agent can read what each release changed before an upgrade. `@spree/docs` ships the file from Spree 6.1; with the 6.0 docs it is not there yet.

- [#15397](https://github.com/spree/spree/pull/15397) [`51b926c`](https://github.com/spree/spree/commit/51b926c4ca68cb4cf2f9a0b577b3eac3059fcd37) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - A new project no longer gets a `CLAUDE.md`. `AGENTS.md` is the only agent instruction file, so every coding agent follows the same instructions. Claude Code 2.1.281 and later reads it when a project has no `CLAUDE.md` (most sessions do from 2.1.277). On an older Claude Code, add a `CLAUDE.md` containing `@AGENTS.md` next to each `AGENTS.md`: the project root, `server/` and each app under `apps/`. The root `AGENTS.md` now points at `apps/storefront/AGENTS.md` for the storefront.

- [#15214](https://github.com/spree/spree/pull/15214) [`4fb405e`](https://github.com/spree/spree/commit/4fb405e8a88705d7abc930e89a3e13cc93a831ee) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The agent instructions of a new project say that Spree images are published only at `ghcr.io/spree`, and that nothing on Docker Hub is official.
  
  They also say that Docker keeps a cached base image until it pulls, that production images are built with `docker build --pull`, and to tell the developer when `spree dev` reports a newer base image.

## 2.5.1

### Patch Changes

- [#15236](https://github.com/spree/spree/pull/15236) [`321d9f0`](https://github.com/spree/spree/commit/321d9f0b0d00e71e0354a686b1dcf2a95d99bd54) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `create-spree-app` now ships its `CHANGELOG.md`, so what changed in the installed version can be read in `node_modules/create-spree-app/`.

## 2.5.0

### Minor Changes

- [#15205](https://github.com/spree/spree/pull/15205) [`92394a3`](https://github.com/spree/spree/commit/92394a31735510bbb1097f0c80ea9e944ddf3554) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - New projects now depend on `@spree/docs` on the Spree major (`^6.0.0-0`) instead of `latest`, since the docs package now carries the Spree version. Their agent skills come from the `spree/agent-skills` release tagged for the Spree version, and their `AGENTS.md` describes the local docs and skills as matched to the project's Spree version, tells agents to compare the installed docs version with the server's in `spree info`, and no longer recommends the deprecated `spree rspec`, `spree routes`, `spree rails` and `spree rake` commands.

### Patch Changes

- [#15215](https://github.com/spree/spree/pull/15215) [`b63350e`](https://github.com/spree/spree/commit/b63350e16bb7b0a8fa7c40c0f0624e951eba6026) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - After starting services, pressing Ctrl+C in `create-spree-app` now prints what to do next: `cd` into the project, then `pnpm run dev` to start the store (finishing setup if Ctrl+C interrupted it), or `pnpm spree stop` to stop containers that are still running. Before, Ctrl+C also ended the `npx` / `pnpm dlx` wrapper, so the setup exited without saying what to do next. Every `cd` hint now uses the path the project was created at, such as `projects/my-store`, instead of only its folder name.

- [#15196](https://github.com/spree/spree/pull/15196) [`78b297e`](https://github.com/spree/spree/commit/78b297e65e95d278dae6e6375c1875ea542ef6c0) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - New projects' agent instructions now describe in one line that `spree generate` ejects a project still on the prebuilt image, instead of a whole section.

## 2.4.2

### Patch Changes

- [#14989](https://github.com/spree/spree/pull/14989) [`70ab2cd`](https://github.com/spree/spree/commit/70ab2cd786ea4395c1669563fcb4b942267c7080) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - When the mail catcher's usual ports are taken, the installer now says what is usually holding them and how to free them.

## 2.4.1

### Patch Changes

- [#14975](https://github.com/spree/spree/pull/14975) [`f86d75c`](https://github.com/spree/spree/commit/f86d75c467ca0fb39886a9d9813d59dfd7f73ccc) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Renamed the CLI commands and flags that were named after Rails tools, so each command describes what it does rather than which Rails tool runs it. `spree test` replaces `spree rspec`, `spree add <extension>` replaces `spree bundle add`, `spree migrate:rollback --steps n` replaces `STEP=n`, `spree build --reset-deps` replaces `--reset-bundle`, and `spree plugin new` takes `--backend-name` / `--no-backend`. `spree rails`, `spree rake`, `spree bundle`, `spree routes`, `spree rspec` and the old flags still work and print a notice naming the replacement; they will be removed in Spree 7.0. `spree test` now creates the test database when it is missing, so the suite runs on a fresh project with no setup step. Also fixed the setup-link hint `spree init` printed, which named a command that does not exist.

## 2.4.0

### Minor Changes

- [#14906](https://github.com/spree/spree/pull/14906) [`6bcdb66`](https://github.com/spree/spree/commit/6bcdb66e72b73777dbff5b6f6487e649f5b54c43) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - New projects now ask whether to install the Spree agent skills (default yes; `--agent-skills` / `--no-agent-skills` skip the question). The generated `AGENTS.md` is now the main instructions file for coding agents, with `CLAUDE.md` importing it, and it requires agents to run every command through the Spree CLI. `spree add dashboard` and `spree add seller-dashboard` now include a `CLAUDE.md` that imports the app's `AGENTS.md`, so Claude Code reads it too.

- [#14908](https://github.com/spree/spree/pull/14908) [`02ac2cf`](https://github.com/spree/spree/commit/02ac2cf3c34c09235132b3a5ef7724d4a78ccb89) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `spree add ai`, which installs the Spree agent skills and connects Claude Code, Cursor and VS Code to the Spree docs MCP server, so existing projects can get the same AI agent setup as new ones. It keeps the servers a project's config files already list and is safe to re-run. New projects now run it during setup: the agent skills question reads "Set up AI coding agents?" and covers both, and `--docs-mcp` / `--no-docs-mcp` answer the docs half on their own.

### Patch Changes

- [#14926](https://github.com/spree/spree/pull/14926) [`e0e980e`](https://github.com/spree/spree/commit/e0e980e3443f871c1be1f043766987948b019115) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree add <extension>` installs an official extension in one step: Stripe, PayPal, Adyen, Avalara AvaTax, Klaviyo, EasyPost, Meilisearch, the MCP server and OpenTelemetry. It ejects a project still on the prebuilt image (after asking), adds the gem at the right version, runs the extension's installer and migrations, installs its dashboard plugin when it has one, and restarts a running server. A failed install puts the Gemfile back as it was. Extensions outside the list install with `spree add --gem <name> --npm <package>`, after a confirmation. New projects' agent instructions point coding agents at `spree add`.

## 2.3.1

### Patch Changes

- Released alongside Spree 6.0.0.rc2 and `@spree/cli` 3.3.0. No changes of its own.

## 2.3.0

### Minor Changes

- [#14847](https://github.com/spree/spree/pull/14847) [`7d9bc01`](https://github.com/spree/spree/commit/7d9bc01dd82ba12938453caf76aa04e1b0c2637f) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added the `--seller-dashboard` option, which includes the Seller Panel without asking. Together with `--no-start` and `--no-storefront` it lets scripts and CI create a project with no prompts.

## 2.2.0

### Minor Changes

- [#14814](https://github.com/spree/spree/pull/14814) [`992b25e`](https://github.com/spree/spree/commit/992b25e00dc6b3ba9941f7223dd4d8cd17a25271) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Made the marketplace seller panel optional: `create-spree-app` now asks whether to install it (yes by default) and accepts `--no-seller-dashboard`. Added `--no-dashboard` for projects that are happy with the built-in admin dashboard; `--react-dashboard` is deprecated and does nothing. Apps are now set up in a consistent order — dashboard, seller panel, then storefront — and the storefront step looks the same as the others. `spree init` also installs the seller panel's dependencies, and both tools now point projects without their own dashboard at the built-in one instead of saying no admin is installed.

### Patch Changes

- [#14828](https://github.com/spree/spree/pull/14828) [`f61ff68`](https://github.com/spree/spree/commit/f61ff68db21d08385f743dc0bf46575fba0b284a) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Merged `spree update` into `spree upgrade`, which now upgrades both prebuilt-image and ejected projects and also updates the `@spree/*` packages of the project root and the dashboard apps. `spree update` keeps working for one release with a deprecation warning. New projects get an `upgrade` script instead of `update`.

## 2.1.0

### Minor Changes

- [#14710](https://github.com/spree/spree/pull/14710) [`36df7c7`](https://github.com/spree/spree/commit/36df7c72be7b41d46c29bb0445244e18fedecae0) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - New projects get Active Record encryption keys: the generated `.env` now includes `ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY`, `ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY` and `ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT`, so webhook signing secrets, payment gateway customer IDs and OAuth tokens are encrypted at rest out of the box instead of being stored in plain text.

### Patch Changes

- [#14703](https://github.com/spree/spree/pull/14703) [`9e41f7d`](https://github.com/spree/spree/commit/9e41f7da03a9fd87050a78033620225922574d14) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The generated README and the closing summary no longer point at a Rails admin at `/admin`, which Spree 6 does not have; without the React Dashboard, the summary shows the command that adds it. The subscriber example uses `order.placed` rather than the deprecated `order.completed`. The relocated `render.yaml` always builds `server/Dockerfile`, whether the starter's Blueprint was written for this layout or for deploying the starter on its own.

## 2.0.2

### Patch Changes

- [#14667](https://github.com/spree/spree/pull/14667) [`53008b4`](https://github.com/spree/spree/commit/53008b4a30eeca633206e726f0303f1f8c0673d3) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Point the generated agent instructions at files that exist.

  The scaffolded `AGENTS.md` sent dashboard work to a README that has since gained its own `AGENTS.md`, said nothing about the seller panel every project receives, listed a documentation directory that was renamed, and demonstrated a Ransack filter on `state`, which is no longer a queryable column.

## 2.0.1

### Patch Changes

- Fixed first-run setup failing partway through, and scaffolded both admin apps.

  Several failures could leave a new project unusable: minting the CLI's API key raised "Name has already been taken" on any re-run, so a setup interrupted for any reason could never be completed; Mailpit's ports were not probed like the web port, so another Spree project or a local mail catcher failed `docker compose up` with a raw Docker daemon error; sample data was loaded before first-run setup created an admin to own it, aborting the run; and a failed key mint reported that the stack was not running, sending operators after a stack that was running fine.

  Scaffolds also create `apps/seller-dashboard` alongside `apps/dashboard` (`spree add seller-dashboard` adds it to an existing project). The React Dashboard is the admin in Spree 6, so it is no longer opt-in behind a flag, and first-run setup no longer prompts for an admin email and password — the account is created on the dashboard's own setup screen, which the browser opens automatically.

## 2.0.0

### Major Changes

- [#14431](https://github.com/spree/spree/pull/14431) [`aab4b5c`](https://github.com/spree/spree/commit/aab4b5ca517d2ef559a5ba292965d66bd2d6f38d) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Scaffolded apps no longer ship with a known admin password.

  Spree 6.0 replaces the seeded `spree@example.com` / `spree123` account with a first-run setup screen, so a new project no longer starts life with credentials that are public knowledge:

  - The scaffold summary and the generated README point at first-run setup instead of printing an email and password.
  - The first run opens the setup link, where you create the admin account and name the store.
  - The exported `DEFAULT_ADMIN_EMAIL` and `DEFAULT_ADMIN_PASSWORD` constants are gone.

### Minor Changes

- Added the marketplace Seller Panel to project scaffolding and deployment.

  `spree add seller-dashboard` scaffolds the panel into `apps/seller-dashboard/`, and `create-spree-app` now creates both admin apps. The CLI bundles the seller-panel starter template alongside the dashboard one, so the Spree starter's Docker image can bake both and serve the panel at `/sellers`.

## 1.2.1

### Patch Changes

- [`61f85af`](https://github.com/spree/spree/commit/61f85af83531f3bf5f17aaf105f144b02336d73c) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Auto-enable the storefront wholesale B2B portal on sample-data scaffolds: create-spree-app writes `SPREE_WHOLESALE_CHANNEL=wholesale` into the storefront `.env.local`, and setup output points at the portal (`/wholesale`) with the buyer-approval flow. The portal runs on the default publishable key — no extra key or backend changes involved.

## 1.2.0

### Minor Changes

- [`70ff9ac`](https://github.com/spree/spree/commit/70ff9ac7278a520521f4eeba9fd55f3802a4f6fb) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Support the pnpm-native storefront template (spree/storefront now ships a `pnpm-lock.yaml` and pins pnpm via `packageManager`):
  - Point the relocated storefront CI's `pnpm/action-setup` and setup-node dependency cache at `apps/storefront/` — both resolve from the repo root by default, where the storefront's package.json and lockfile don't exist in the generated layout, failing the workflow outright on pnpm scaffolds.
  - Stamp `packageManager` into the generated root package.json on pnpm scaffolds (steers corepack, and doubles as the pnpm version fallback for root-run workflows); omitted for npm/yarn scaffolds.
  - Install the cloned storefront with `--frozen-lockfile` under pnpm so template manifest/lockfile drift fails loudly instead of resolving silently to an untested tree.
  - Default the generated README/CLAUDE.md command examples to pnpm, matching the package-manager detection default.
  - On yarn scaffolds, run storefront-scoped installs and command examples with pnpm — corepack-managed Yarn refuses to run inside the pnpm-pinned template, while the same corepack setup provisions the pinned pnpm on demand. npm scaffolds keep npm, which ignores the pin and keeps working.

## 1.1.4

### Patch Changes

- Generated projects now test the storefront against their own customized
  backend, not stock Spree. The storefront's CI workflow is relocated to the
  project root (as `storefront-ci.yml`, renamed so it doesn't shadow the backend
  check) and adapted to build `backend/Dockerfile` into a local image, which the
  end-to-end suite boots via the new `SPREE_IMAGE` override — so E2E exercises the
  exact Spree the project deploys, extensions and seed data included.

## 1.1.3

### Patch Changes

- Single-node deployment out of the box: the relocated `render.yaml` now
  deploys the backend as a Docker service built from the repo root (verbatim
  from the starter — no more `rootDir` rewriting), so the ejected backend and
  your customized `apps/dashboard` ship in one image with the dashboard
  served same-origin at `/dashboard`. New projects also get a root
  `.dockerignore` keeping that build context to sources.

## 1.1.2

### Patch Changes

- The React Dashboard is no longer prompted for — it's a work-in-progress
  Developer Preview, and a yes/no prompt reads as a recommendation. Include it
  with the new `--react-dashboard` flag (or later via `spree add dashboard`);
  the `--no-dashboard` flag is gone with the prompt.

- Cut the duplicate output when scaffolding with the React Dashboard: the
  delegated `spree add dashboard` summary card is suppressed (its content
  lives in the main card), and the success card plus generated README present
  the dashboard's dev server as THE admin — the `cd apps/dashboard &&
pnpm dev` command with the admin credentials and a dim classic-admin
  pointer — instead of two admins where only the classic one carried
  credentials. `spree dev` co-runs that dev server with the API (one command,
  whole environment), so the printed URL is live as soon as the stack is up.
  For testing unreleased CLIs, the `SPREE_CLI_VERSION` env var overrides the
  scaffolded `@spree/cli` dependency spec (a range or a `file:` tarball path
  — same name as the starter Dockerfile's ARG). The scaffolded pin's floor is
  now `^2.4.4` — the CLI behavior the scaffold relies on; an older resolve
  would reject the new flags and silently drop the dashboard phase. Projects scaffolded without the dashboard keep the classic
  `/admin` block exactly as before. User-facing wording now calls the Rails
  app what it is to a storefront/dashboard developer — the Spree API
  ("Customize the Spree API", "Start the Spree API") — ahead of the planned
  `backend/` → `api/` directory rename. Requires `@spree/cli` 2.4.4.

## 1.1.1

### Patch Changes

- A finished `create-spree-app` run now always means a working app. The
  optional storefront and React Dashboard phases used to abort the whole
  scaffold on failure — before the final setup phase (`spree init`: fresh
  image pull, seeded database, API keys) ever ran — leaving a project whose
  first boot silently started a stale, locally cached Spree image. Those
  phases now warn and continue with a recovery command, cleaning up their
  partial `apps/` directory so the recovery command actually works, and setup
  always runs. Project docs (README.md, CLAUDE.md, dependabot.yml) are
  generated after those phases from their actual outcomes, so they never
  document an app whose setup failed. When services can't start during
  scaffolding (`--no-start`, Docker off), the first `spree dev` completes
  setup automatically (requires `@spree/cli` 2.4.2), honoring the sample-data
  choice now persisted in `.env` (`SPREE_SAMPLE_DATA`), and the printed next
  steps plus the generated README reflect that — nobody has to know
  `spree init` exists.

## 1.1.0

### Minor Changes

- Offer the React Dashboard (Developer Preview) as an optional component: a new
  prompt (and `--no-dashboard` flag) scaffolds it into `apps/dashboard/` by
  delegating to the project-local `spree add dashboard` (the CLI bundles the
  starter template with version pins matching its release), and wires the
  README, CLAUDE.md, and Dependabot config.

New projects now default to **pnpm** when it's installed — it's what the
Spree packages and docs are built around. An explicit invoking agent
(`pnpm create spree-app`, `yarn create spree-app`) and the
`--use-npm`/`--use-yarn`/`--use-pnpm` flags still win, and npm remains the
fallback when pnpm is absent. The generated README, CLAUDE.md, and next-steps
output now render commands for the chosen package manager instead of
hardcoding npm.

## 1.0.8

### Patch Changes

- Relocate the generated project's Render Blueprint (`render.yaml`) to the repository root and add `rootDir: backend` to every buildable service. In the wrapper layout the Rails app lives under `backend/`, so a Blueprint left in that subdirectory is invisible to Render and, without `rootDir`, its services build from the wrong directory — the deploy fails. The commented-out worker template is adjusted too, so uncommenting it still deploys correctly. Managed services (Redis, database) are left untouched.

## 1.0.7

### Patch Changes

- Fix and tidy the generated project's CI for the nested `backend/` layout. The relocated `backend-ci.yml` now points `ruby/setup-ruby` and the `bin/rails`/`bundle` steps at `backend/`, so `ruby/setup-ruby` finds `.ruby-version` instead of failing with "input ruby-version needs to be specified". The starter's `release.yml` (which publishes the official Spree image) and its standalone `README.md` are no longer carried into the generated project.

## 1.0.6

### Patch Changes

- Improve generated README and post-create next steps with links to the Spree documentation, Discord, and CLI.

## 1.0.5

### Patch Changes

- Fix the `spree api` product-create example in the generated project README and CLAUDE.md. The sample payload now ships a `prices` array with a quoted string amount (`"29.99"`) instead of an unsupported top-level `price` scalar, matching the Admin API's expected shape.

## 1.0.4

### Patch Changes

- Generated projects now document the Admin API CLI: `api`/`auth`/`api-key` passthrough scripts in `package.json`, an Admin API section in the README and CLAUDE.md showing `npx spree api get products` (works against the read-only key minted during setup), and the global-install option for a bare `spree` command.

- Scaffolded `.gitignore` now excludes `.spree/` — the local Admin API credentials directory used by `spree api` / `spree auth`.

## 1.0.3

### Patch Changes

- Fix `docker-compose.dev.yml` to bind-mount `./backend` instead of the project root. The scaffolded dev compose adjusted the build context for the wrapper layout but kept the starter's `.:/rails` source mount, so `spree eject` failed with `exec: "bin/rails": stat bin/rails: no such file or directory`.

## 1.0.2

### Patch Changes

- Scaffolded projects now reference the Spree agent skills (`npx skills add spree/agent-skills`) in the generated AGENTS.md/CLAUDE.md and post-create next steps, and the generated README documents the new `spree dev` foreground behavior (streams logs, Ctrl+C stops the app).

## 1.0.1

### Patch Changes

- Remove stale Mailpit references from the generated project README. Mailpit is no longer part of the docker-compose services.

## 1.0.0

### Major Release

Stable release of `create-spree-app` for Spree Commerce 5.4.0. Scaffolds a complete Spree project with Docker, Meilisearch, and optional Next.js storefront. Now requires stable `@spree/cli` ^2.0.0.

## 0.5.1

### Patch Changes

- Bump @spree/cli dependency to 2.0.0-beta.7 which includes search index initialization during `spree init`.

## 0.5.0

### Minor Changes

- Add Meilisearch to docker-compose.yml for built-in full-text search with typo tolerance, relevance ranking, and faceted filtering. Meilisearch runs automatically alongside PostgreSQL and Redis — no additional setup needed for development.

## 0.4.0

### Minor Changes

- Always include `backend/` directory (cloned from spree/spree-starter) with full Rails app for backend customization. Add `docker-compose.dev.yml` for local builds. Add `spree eject` script. Storefront is now optional via `--no-storefront` flag. Upgrade to PostgreSQL 18.

## 0.3.3

### Patch Changes

- Bump `@spree/cli` dependency to `2.0.0-beta.5`

## 0.3.2

### Patch Changes

- Bump `@spree/cli` dependency to `2.0.0-beta.4`

## 0.3.1

### Patch Changes

- Updated storefront repository URL from `spree/nextjs-starter-spree` to `spree/storefront`

## 0.3.0

### Minor Changes

- Integrate `@spree/cli` for day-to-day project management — scaffolded projects now include `@spree/cli` as a dependency with convenience scripts (`spree dev`, `spree stop`, `spree update`, `spree logs`, `spree console`, etc.)
- Delegate first-run setup to `spree init` — database seeding, API key creation, sample data loading, and browser open are now handled by the CLI instead of the scaffolder
- Rewrite Docker Compose template: switch from Solid Queue to Sidekiq + Redis, add Mailpit for local email, use YAML anchors for DRY config
- Use sequential port selection via `get-port` with `portNumbers()` range instead of random ports
- Add Mailpit URL to generated README

## 0.2.2

### Patch Changes

- Replace giget with `git clone --depth 1` for downloading storefront template — fixes EACCES cache permission errors and reduces bundle size by 75%

## 0.2.1

### Patch Changes

- Fix EACCES permission error when downloading storefront template by pre-creating the giget cache directory

## 0.2.0

### Minor Changes

- Add dynamic port detection using get-port — if port 3000 is in use during scaffold, automatically picks the next available port. Add `--port` CLI flag for explicit override. Add `npm run stop` command.

## 0.1.2

### Patch Changes

- Add background worker service to Docker Compose for Solid Queue job processing, rename service from `spree` to `web`/`worker`

## 0.1.1

### Patch Changes

- Fix Docker compose template: use DATABASE_URL for production, set separate database URLs for cache/queue/cable, disable SSL for local development, and load SECRET_KEY_BASE via env_file
