# @spree/cli

## 3.9.2

### Patch Changes

- `spree upgrade` moves a project that pins an older pnpm onto pnpm 12, the version new projects pin: the root and each admin app get the new `packageManager` and are reinstalled, and the root gets a `pnpm-workspace.yaml` that exempts `@spree/*` from pnpm's one-day wait for new versions. Projects created before Spree 6.1 pin pnpm 10 in the root and pnpm 11 in `apps/dashboard` and `apps/seller-dashboard`, but installed both with pnpm 10, and the upgrade stopped at the admin apps with `ERR_PNPM_UNEXPECTED_STORE`, after the server had moved and before its migrations ran. A directory whose `package.json` still holds a `pnpm` field, which pnpm 12 ignores, keeps its pin, and the command says how to move it. Commit the changed `package.json`, `pnpm-lock.yaml` and `pnpm-workspace.yaml` files with the rest of the upgrade.

  The question before the move onto the Spree base image no longer lists `server/Gemfile` among the files it replaces: only the Gemfile's Ruby pin is loosened, and the question says so.

## 3.9.1

### Patch Changes

- [#15563](https://github.com/spree/spree/pull/15563) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree upgrade` removes the 1.x version from `gem 'image_processing'` in the project's `Gemfile` and updates that gem with Spree. Spree 6.1 needs `image_processing` 2, and projects created before it pin the gem to `~> 1.2`: with that line Bundler kept Spree on 6.0 and reported no error, so the upgrade looked done while nothing had moved.

## 3.9.0

### Minor Changes

- [#15554](https://github.com/spree/spree/pull/15554) [`9a5a79b`](https://github.com/spree/spree/commit/9a5a79bec427a0379edf8f7f0e729f551606b738) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The CLI runs its operations commands inside a deployed image. When `SPREE_CLI_RUNNER=direct` is set, `spree migrate`, `migrate:status`, `migrate:rollback`, `task`, `upgrade`, `console`, `seed` and `exec` run in the current environment instead of through Docker Compose, and need no `docker-compose.yml`. There, `spree upgrade` runs only the post-deploy upgrade steps (with the same `--plan`, `--step` and `--to` flags) and `spree migrate` applies the migrations already in the app without copying any from the gems. Every other command stops and says it belongs on the developer's machine.

- [#15400](https://github.com/spree/spree/pull/15400) [`abc64cd`](https://github.com/spree/spree/commit/abc64cde2013a1ba476d920eeba06db1db78f600) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `spree docs`, which searches the Spree docs a project installs with `@spree/docs`, offline. With no words it prints where the docs are, their sections and the online entry points; with words it prints the best matching pages, title and heading matches first. `--json` prints the results as JSON, and `--limit` caps them. `spree api-key list` and `spree auth list` also take `--json`; neither prints more than the first 12 characters of a secret key.

- [#15379](https://github.com/spree/spree/pull/15379) [`1f1fb6f`](https://github.com/spree/spree/commit/1f1fb6f56b87ce43c484e1dd9caeffbe975cae75) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree eject` now copies your data into the new development database, so the admin account, products, settings and API keys are still there afterwards. It used to start an empty database. Pass `--fresh` to skip the copy and start empty. A development database left by an earlier eject is always kept. A project whose prebuilt image is on a newer Spree than `server/` is not copied: the command stops and names `--fresh`.

- [#15214](https://github.com/spree/spree/pull/15214) [`4fb405e`](https://github.com/spree/spree/commit/4fb405e8a88705d7abc930e89a3e13cc93a831ee) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The CLI works with projects built on the Spree base image, `ghcr.io/spree/spree-base`. Such a project runs the published build image in development, so `spree build` pulls the newer base image where it used to rebuild, and `spree eject` and the database setup no longer expect a `build:` section in the compose file. `spree build --production` builds a Dockerfile on the base image from the project root.
  
  `spree upgrade` moves a project onto the base image when it reaches Spree 6.1: it replaces `server/Dockerfile` and `docker-compose.dev.yml` (and `docker-compose.yml` in an ejected project) with the stock ones on the base, and changes `ruby file: '.ruby-version'` in the `Gemfile` to accept any patch of that Ruby minor. At a terminal it asks first, with yes as the default, and with `--yes` it makes the move, so an upgrade run by a script or a coding agent makes it too. On an ejected project whose app is running, it then recreates the app container on the base image. The move is made for the stock files: if you changed your Dockerfile or compose file, pass `--no-base-image` to keep your own Docker build, or bring your changes back afterwards.
  
  `spree dev` says when the registry has a newer build of the base image than the one on your machine, and to run `spree build` to pull it. It asks the registry at most once a day and never delays the start.

### Patch Changes

- [#15445](https://github.com/spree/spree/pull/15445) [`74fed8d`](https://github.com/spree/spree/commit/74fed8dd3483b9de579987c3bbaeedae3c7ad8fc) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The root `.dockerignore` that `spree build --production` writes for a project now also leaves out the root `.env*` files, and `config/master.key` and `config/credentials/*.key` under `server/` and `backend/`, so secrets stay out of the build context. An existing `.dockerignore` is never rewritten: add `.env*`, `server/.env*`, `server/config/master.key` and `server/config/credentials/*.key` to yours. A project that still has a `backend/` directory adds the same three `backend/` lines. A project with an older Dockerfile builds from the `server/` or `backend/` directory, so the `.dockerignore` in that directory applies: check that it lists `.env*`, `config/master.key` and `config/credentials/*.key`.

- [#15128](https://github.com/spree/spree/pull/15128) [`b45cbc8`](https://github.com/spree/spree/commit/b45cbc8b82e1e900111dcf27b35ca19957f9882d) Thanks [@mad-eel](https://github.com/mad-eel)! - `spree add klaviyo` now requires `spree_klaviyo` at the project's Spree version or newer, since Klaviyo ships with Spree from 6.1. Before, it resolved to the 1.x gem, which does not run on Spree 6. On Spree 6.0 the command stops before it changes anything and says to upgrade first, because no `spree_klaviyo` release runs on 6.0.

- [#15482](https://github.com/spree/spree/pull/15482) [`0c45aeb`](https://github.com/spree/spree/commit/0c45aeb88891179187f6f004821a6ebc85fde6d1) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The dashboard and Seller Panel templates that `spree add` copies, and the `spree plugin new` template, now pin pnpm 12.26.0 in `packageManager`, with the tarball hash Corepack verifies.

- [#15562](https://github.com/spree/spree/pull/15562) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Without a terminal and without `--yes`, `spree upgrade` now stops with an error that says how to run it again. It used to end at its first question with nothing done and exit code 0, which a script or a coding agent read as success.

- [#15376](https://github.com/spree/spree/pull/15376) [`c76d90a`](https://github.com/spree/spree/commit/c76d90acc0726ef57a5d1fd05939bad61e6e428d) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree upgrade` on Spree 6.1 or later adds the scheduled jobs the release needs to the `config/recurring.yml` of a project that runs from its own source, as the last upgrade step. The "Next steps" panel now asks you to review and commit that file instead of comparing it with the upgrade guide by hand. `spree task install:recurring_jobs` runs the step alone.

## 3.8.2

### Patch Changes

- [#15329](https://github.com/spree/spree/pull/15329) [`c4aa085`](https://github.com/spree/spree/commit/c4aa0859913bde02a81b5a015e7017f9f6992286) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree add avatax` installs the Spree 6 Avalara AvaTax gem, `spree_avalara`, at the project's Spree version or newer, instead of the 5.x `spree_avatax_official` extension. `spree add avalara` installs the same gem.

- [#15295](https://github.com/spree/spree/pull/15295) [`1c39a7b`](https://github.com/spree/spree/commit/1c39a7b88d5ca199ff457e5f98d158d09202a349) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The read-only API key the CLI creates for itself while setting up a project no longer emails the store's admins about a new Admin API key. Keys created with `spree api-key create` still do.

## 3.8.1

### Patch Changes

- [#15236](https://github.com/spree/spree/pull/15236) [`321d9f0`](https://github.com/spree/spree/commit/321d9f0b0d00e71e0354a686b1dcf2a95d99bd54) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `@spree/cli` now ships its `CHANGELOG.md`, so what changed in the installed version can be read in `node_modules/@spree/cli/`.

- `spree add adyen` installs the `spree_adyen` gem at the project's Spree version. Adyen ships with Spree from 6.0.6; before, the command resolved to the old 0.x gem, which does not run on Spree 6.

## 3.8.0

### Minor Changes

- [#15196](https://github.com/spree/spree/pull/15196) [`78b297e`](https://github.com/spree/spree/commit/78b297e65e95d278dae6e6375c1875ea542ef6c0) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree generate` now ejects a project still on the prebuilt image before running, after asking, because the prebuilt image never loads files written to `server/`. With no terminal to ask in, it stops and prints the exact `spree generate --yes …` command to run once the developer agrees. The deprecated `spree bundle add <gem>` now installs the gem through `spree add`, and `spree bundle add|remove|install|update|lock` refuses on a project that is not ejected instead of changing nothing. New projects' agent instructions describe this in one line instead of a section.
  
  `spree eject` now switches `docker-compose.yml` over only after the development database is prepared and the stack is up, so an eject that stops part-way no longer leaves a project that looks ejected but still runs the prebuilt image. The next command that needs an ejected project ejects it again.
  
  `spree add dashboard --template` and its environment variables now accept only a local directory or an `https://`, `ssh://`, `git://` or `user@host:path` git URL, so a value like `ext::…` can no longer reach git transports that run commands.

- [#15202](https://github.com/spree/spree/pull/15202) [`7e92938`](https://github.com/spree/spree/commit/7e9293894062290133d16bc89bd44579cd48144e) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree generate` now prints a short summary instead of the generator's full output: the files it created, changed or skipped (as paths from where you ran it, so `server/app/...` from a project root), anything the generator says on its own, and the next commands to run, such as `spree restart` after an initializer changed, `spree migrate` after a new migration and `spree test` for new specs. Rails boot and Docker output stay hidden unless the generator fails, when everything it printed is shown and the command exits with its exit code. Pass `--verbose` before the generator name for the full output. A generator that asks a question, such as whether to overwrite a file, still shows the question and reads the answer.

- [#15205](https://github.com/spree/spree/pull/15205) [`92394a3`](https://github.com/spree/spree/commit/92394a31735510bbb1097f0c80ea9e944ddf3554) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - New projects now depend on `@spree/docs` on the Spree major (`^6.0.0-0`) instead of `latest`, since the docs package now carries the Spree version: `@spree/docs@6.0.4` documents Spree 6.0.4. `spree upgrade` moves it with the server like the dashboard packages, and rewrites the `latest` spec of older projects to the server's version.
  
  `spree add ai` and `spree upgrade` now install the Spree agent skills from the `spree/agent-skills` release tagged for the Spree version (the newest tag on its minor line that is not newer), instead of the main branch. `skills-lock.json` records that release. When the line has no release yet, the skills still come from the main branch. Moving to another release removes the Spree skills it no longer has; skills from other sources are left alone.
  
  New projects' `AGENTS.md` describes the local docs and the skills as matched to the project's Spree version, tells agents to compare the installed docs version with the server's in `spree info`, and no longer recommends the deprecated `spree rspec`, `spree routes`, `spree rails` and `spree rake` commands.

### Patch Changes

- [#15215](https://github.com/spree/spree/pull/15215) [`b63350e`](https://github.com/spree/spree/commit/b63350e16bb7b0a8fa7c40c0f0624e951eba6026) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree dev` and `spree init` now stop the dashboard dev server when the terminal closes or the CLI receives SIGTERM, instead of leaving it running and holding its port.

- [#15209](https://github.com/spree/spree/pull/15209) [`a93b8d5`](https://github.com/spree/spree/commit/a93b8d5e52345e374cc45494eb7fb6cf084dabc4) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree init` no longer stops when pulling the latest images fails, for example on Docker Hub's anonymous rate limit or without network. It starts the images already on the machine; only an image that was never pulled still fails.
  
  `spree init --detach` exits once setup is done and leaves the stack running, instead of starting the dashboard dev server and streaming logs, so scripted installs can continue.

## 3.7.0

### Minor Changes

- [#15171](https://github.com/spree/spree/pull/15171) [`42c7a92`](https://github.com/spree/spree/commit/42c7a92e56290a585938556e1becc3f1ce7c9974) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree upgrade` now offers to update the Spree agent skills. When `skills-lock.json` lists skills from `spree/agent-skills`, it asks, then installs every skill from the main branch right after the `@spree/*` packages, so installed skills move to the newest version and new ones are added. A failed download only warns, now with the `skills` CLI's own reason, and `--yes` accepts the update.

### Patch Changes

- [#15176](https://github.com/spree/spree/pull/15176) [`8a1a876`](https://github.com/spree/spree/commit/8a1a8765c15209a60e4eb8bfc447fb90adfbebd9) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `spree info`, which prints the anonymised diagnostics report a Spree server gives for bug reports: Spree and gem versions, runtime, infrastructure, settings changed from their defaults and recent Spree errors. `--json` prints it as JSON and `--issue` opens a GitHub issue with the report filled in.

- [#15127](https://github.com/spree/spree/pull/15127) [`9495a16`](https://github.com/spree/spree/commit/9495a16c22fe379cf41734f6320910a299d88ec2) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree sdk generate` now types a response whose schema is declared inline, such as `{ data: [...] }`, from that schema, as `<Namespace><Method>Response`, instead of as the resource's record; a list declared that way is not wrapped in `PaginatedResponse` again. `x-spree-sdk-method` and `x-spree-sdk-namespace` (`sdk_method` in an rswag spec) name a method and its namespace without an `operationId`, which also names the operation's agent tool, so a path nested under one of the SDK's resources, such as `/carts/{cart_id}/quote_attachments`, can go in a namespace of the extension's own instead of `carts`, which `extend` refuses. A namespace that is not an identifier, and two inline response types of one name, are refused with the path to fix instead of writing a client that does not compile.

## 3.6.3

### Patch Changes

- [#15031](https://github.com/spree/spree/pull/15031) [`d102fb7`](https://github.com/spree/spree/commit/d102fb703abcd184064637015e4b60f46e050bdb) Thanks [@mad-eel](https://github.com/mad-eel)! - `spree add paypal` now asks for `spree_paypal_checkout` at the project's Spree version or newer, since PayPal is released with Spree from 6.0.3. Before, it resolved to the 0.x gem, which does not run on Spree 6. A project on Spree 6.0.0 to 6.0.2 must upgrade Spree to 6.0.3 first.

- [#15113](https://github.com/spree/spree/pull/15113) [`41bbba3`](https://github.com/spree/spree/commit/41bbba3272d9ebd8817842456670db0b72cd3b34) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `spree sdk generate`, which writes the whole client of a package that extends Spree's SDKs from the extension it is for: it runs the extension's `rake spree:openapi:generate` and `rake spree:sdk:serializer_types`, then writes one SDK extension per resource, with a method per documented operation, and the request, filter and response types. The extension is named in the package's `package.json` (`"spree": { "extension": "../my_extension" }`); `--check` fails when the generated files are out of date, and `--no-backend` uses the committed documents.

## 3.6.2

### Patch Changes

- [#15063](https://github.com/spree/spree/pull/15063) [`f114556`](https://github.com/spree/spree/commit/f114556b7bfa7d3b649c035aaea8dadd855d2010) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The `spree` command now starts from `bin/spree.js`, which loads the built `dist/index.js`. Running `spree` works the same as before.

- [#15022](https://github.com/spree/spree/pull/15022) [`8890e33`](https://github.com/spree/spree/commit/8890e33bae96e6edc9e66d92b90feb012561a740) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Removed the CLI's leftover Changesets dev dependencies and scripts; releases run from the repository root. Nothing changes for users of the `spree` command.

## 3.6.1

### Patch Changes

- [#14989](https://github.com/spree/spree/pull/14989) [`70ab2cd`](https://github.com/spree/spree/commit/70ab2cd786ea4395c1669563fcb4b942267c7080) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - When Docker runs out of network addresses, `spree init`, `spree dev` and the other commands that start containers now explain why and how to remove the old networks, instead of showing only the raw Docker error.

## 3.6.0

### Minor Changes

- [#14975](https://github.com/spree/spree/pull/14975) [`f86d75c`](https://github.com/spree/spree/commit/f86d75c467ca0fb39886a9d9813d59dfd7f73ccc) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Renamed the CLI commands and flags that were named after Rails tools, so each command describes what it does rather than which Rails tool runs it. `spree test` replaces `spree rspec`, `spree add <extension>` replaces `spree bundle add`, `spree migrate:rollback --steps n` replaces `STEP=n`, `spree build --reset-deps` replaces `--reset-bundle`, and `spree plugin new` takes `--backend-name` / `--no-backend`. `spree rails`, `spree rake`, `spree bundle`, `spree routes`, `spree rspec` and the old flags still work and print a notice naming the replacement; they will be removed in Spree 7.0. `spree test` now creates the test database when it is missing, so the suite runs on a fresh project with no setup step. Also fixed the setup-link hint `spree init` printed, which named a command that does not exist.

## 3.5.0

### Minor Changes

- [#14980](https://github.com/spree/spree/pull/14980) [`6c126ab`](https://github.com/spree/spree/commit/6c126ab0851011b3a10658ba2527a26ef7d4d2e1) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree upgrade` now moves the dashboard packages and the Admin and Seller SDKs to the Spree version. From Spree 6.0 these packages share the version of the Spree gems, and a range on an older line such as `^1.0.0-rc.7` would never reach it on its own. The packages move to the Spree version the server runs after its update, so a CLI built for an earlier release still moves them all the way. A package pinned to an exact version moves to that version and stays pinned; before, `update` left it on the old release while the server moved on. A release candidate pin moving to a final version becomes a `^` range instead, since pnpm writes release candidates back as exact versions on its own. The upgrade then dedupes each app, so a dependency the new release pins, such as `@codemirror/view`, isn't left installed twice and failing type checks. Yarn 2 and later is now also recognised from the `packageManager` field. For a storefront on an older `@spree/sdk` line, the upgrade names the exact range to move to.

### Patch Changes

- [#14978](https://github.com/spree/spree/pull/14978) [`2df9371`](https://github.com/spree/spree/commit/2df9371e81f24b7f7ea8af915fdb2a6ea69c3dbc) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree upgrade`, `spree db:reset` and `spree db:console` now say plainly when Docker is not running, and show Docker's own error for other failures instead of the command that failed.
  
  `spree upgrade` now asks before running the upgrade tasks (data backfills), so they can be skipped like the other steps.

## 3.4.1

### Patch Changes

- [#14948](https://github.com/spree/spree/pull/14948) [`317c01a`](https://github.com/spree/spree/commit/317c01af77) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree upgrade` runs `bundle install` itself when the gems in the container no longer match `Gemfile.lock`, instead of stopping and asking for it, and fails only if the bundle is still broken afterwards.

- [#14966](https://github.com/spree/spree/pull/14966) [`88411f1`](https://github.com/spree/spree/commit/88411f1d4e23847702a1abee7d3195fb9580b078) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The dashboard and seller panel starters now tell search engines not to index them: a `<meta name="robots" content="noindex, nofollow">` in each shell, for a panel served from a static host, alongside the `X-Robots-Tag` header the Rails engine adds when it serves a panel itself.

## 3.4.0

### Minor Changes

- [#14926](https://github.com/spree/spree/pull/14926) [`e0e980e`](https://github.com/spree/spree/commit/e0e980e3443f871c1be1f043766987948b019115) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree add <extension>` installs an official extension in one step: Stripe, PayPal, Adyen, Avalara AvaTax, Klaviyo, EasyPost, Meilisearch, the MCP server and OpenTelemetry. It ejects a project still on the prebuilt image (after asking), adds the gem at the right version, runs the extension's installer and migrations, installs its dashboard plugin when it has one, and restarts a running server. A failed install puts the Gemfile back as it was. Extensions outside the list install with `spree add --gem <name> --npm <package>`, after a confirmation. New projects' agent instructions point coding agents at `spree add`.

- [#14908](https://github.com/spree/spree/pull/14908) [`02ac2cf`](https://github.com/spree/spree/commit/02ac2cf3c34c09235132b3a5ef7724d4a78ccb89) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `spree add ai`, which installs the Spree agent skills and connects Claude Code, Cursor and VS Code to the Spree docs MCP server, so existing projects can get the same AI agent setup as new ones. It keeps the servers a project's config files already list and is safe to re-run. New projects now run it during setup: the agent skills question reads "Set up AI coding agents?" and covers both, and `--docs-mcp` / `--no-docs-mcp` answer the docs half on their own.

- [#14890](https://github.com/spree/spree/pull/14890) [`57469fe`](https://github.com/spree/spree/commit/57469fe727cfaa2b5d77a3857ef593a74737dec5) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree dev` now opens the Admin Dashboard in the browser once it is ready. Pass `--no-open` to skip it.

### Patch Changes

- [#14906](https://github.com/spree/spree/pull/14906) [`6bcdb66`](https://github.com/spree/spree/commit/6bcdb66e72b73777dbff5b6f6487e649f5b54c43) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - New projects now ask whether to install the Spree agent skills (default yes; `--agent-skills` / `--no-agent-skills` skip the question). The generated `AGENTS.md` is now the main instructions file for coding agents, with `CLAUDE.md` importing it, and it requires agents to run every command through the Spree CLI. `spree add dashboard` and `spree add seller-dashboard` now include a `CLAUDE.md` that imports the app's `AGENTS.md`, so Claude Code reads it too.

## 3.3.0

### Minor Changes

- [#14866](https://github.com/spree/spree/pull/14866) [`cbde8fe`](https://github.com/spree/spree/commit/cbde8fef8d27b91ef0cc415f3a7f69135b52113a) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree api upload <file>` uploads a file and prints the `signed_id` to pass to the endpoint that uses it. Add `--private` for documents, imports and digital products.

- [#14854](https://github.com/spree/spree/pull/14854) [`0cb8656`](https://github.com/spree/spree/commit/0cb86561b020e0744e92b60afd10041dcccf0d17) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Added `spree filters types`, which writes TypeScript declarations for an app's own list filters and sort fields from its running backend (or from `bin/rails spree:api:filter_tables` output with `--from`), so the SDKs accept and autocomplete them.

- [#14858](https://github.com/spree/spree/pull/14858) [`b5208d0`](https://github.com/spree/spree/commit/b5208d0ab283797445d8b350d100bcfa9070251b) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree filters types` now writes declarations into every app under `apps/` in one run, each for the SDK that app uses. `--api` and `--out` write a single file for an app outside that layout.

## 3.2.2

### Patch Changes

- [#14748](https://github.com/spree/spree/pull/14748) [`012fcdb`](https://github.com/spree/spree/commit/012fcdb5c258bd5268f880c296394e8ab3b52e08) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Dashboards and seller panels added with `spree add` now pass `typecheck` and `lint` out of the box: the seller panel no longer type-checks its Vite config without Node types, and the generated `biome.json` is formatted the way Biome expects.

## 3.2.1

### Patch Changes

- [#14843](https://github.com/spree/spree/pull/14843) [`6ff684e`](https://github.com/spree/spree/commit/6ff684e20192d4a29b08cb63f356248705d162ec) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree upgrade` now updates the `@spree/*` packages right after the server (gems or image) and before migrations and data backfills, so a failing migration or backfill no longer prevents the `@spree/*` packages from updating.

## 3.2.0

### Minor Changes

- [#14828](https://github.com/spree/spree/pull/14828) [`f61ff68`](https://github.com/spree/spree/commit/f61ff68db21d08385f743dc0bf46575fba0b284a) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Merged `spree update` into `spree upgrade`, which now upgrades both prebuilt-image and ejected projects and also updates the `@spree/*` packages of the project root and the dashboard apps. `spree update` keeps working for one release with a deprecation warning. New projects get an `upgrade` script instead of `update`.

### Patch Changes

- [#14758](https://github.com/spree/spree/pull/14758) [`d1b27e2`](https://github.com/spree/spree/commit/d1b27e2c9dfd87de3ee8b74177b6d3082dc1f394) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fixed `spree eject` failing on a fresh stack with `service "web" is not running`. The development database is now created before the app server starts, since the server exits when that database is missing; `spree init` on an ejected project does the same. Eject also switches older dev compose files to a Postgres health check that only passes once the database server is really up.

- [#14814](https://github.com/spree/spree/pull/14814) [`992b25e`](https://github.com/spree/spree/commit/992b25e00dc6b3ba9941f7223dd4d8cd17a25271) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Made the marketplace seller panel optional: `create-spree-app` now asks whether to install it (yes by default) and accepts `--no-seller-dashboard`. Added `--no-dashboard` for projects that are happy with the built-in admin dashboard; `--react-dashboard` is deprecated and does nothing. Apps are now set up in a consistent order — dashboard, seller panel, then storefront — and the storefront step looks the same as the others. `spree init` also installs the seller panel's dependencies, and both tools now point projects without their own dashboard at the built-in one instead of saying no admin is installed.

- [#14747](https://github.com/spree/spree/pull/14747) [`a0151c1`](https://github.com/spree/spree/commit/a0151c15a268356f5a5ba236850b8ee7405e9ae7) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Fixed the setup screen of a new project reloading while the merchant was filling it in. The generated route file now refers to installed packages by their stable location, and `spree add` generates it right after installing, so the first dev start has nothing to rewrite. Upgrades also no longer rewrite every line of that file, so its diff shows only the pages an upgrade added.

## 3.1.0

### Minor Changes

- [#14710](https://github.com/spree/spree/pull/14710) [`36df7c7`](https://github.com/spree/spree/commit/36df7c72be7b41d46c29bb0445244e18fedecae0) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - New `spree encryption init` command adds Active Record encryption keys (`ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY`, `_DETERMINISTIC_KEY`, `_KEY_DERIVATION_SALT`) to an existing project's `.env`, so Spree encrypts webhook signing secrets, payment gateway customer IDs and OAuth tokens at rest instead of storing them in plain text. It never overwrites keys that are already set. `spree encryption init --print` only prints a fresh set, for your production host.

### Patch Changes

- [#14703](https://github.com/spree/spree/pull/14703) [`9e41f7d`](https://github.com/spree/spree/commit/9e41f7da03a9fd87050a78033620225922574d14) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree plugin new` now scaffolds a dashboard plugin that installs against the current dashboard. Its `@spree/admin-sdk` and `@spree/dashboard-*` peer ranges come from the versions released alongside the CLI, instead of old `0.x` ranges no published package matched. The plugin package also gains a `build` script, so `pnpm build` at the plugin root no longer fails, and a `sideEffects` entry so bundlers never drop the import that registers the plugin. The generated README no longer describes an `engine/` directory the CLI does not create.

  `spree build --production` builds from the project root again with the current starter Dockerfile, so a customized `apps/dashboard` is included in the image instead of being left out.

- [#14697](https://github.com/spree/spree/pull/14697) [`f43bed2`](https://github.com/spree/spree/commit/f43bed2cdbfb35df3d9d5d10d3b6c3cc13e7f168) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree upgrade` no longer reminds you to schedule `Spree::StockReservations::ExpireJob`, a Spree 5.5 step that every 5.6 installation has already done. The "Next steps" panel now points you at your scheduled jobs and behavior changes in the upgrade guide and links to a page that exists. `spree upgrade --plan` now lists the same data backfills a real run executes after the Spree gems are bumped, instead of nothing.

## 3.0.2

### Patch Changes

- [#14644](https://github.com/spree/spree/pull/14644) [`6723b99`](https://github.com/spree/spree/commit/6723b99bdf8453f6e3a2a6666211f69d658f566e) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree init` says where sample data comes from. A run that seeds no admin (no `--admin-email`) cannot load sample data, since its imports need an owner, so init now points at the setup screen's own "Load sample data" option instead of skipping silently. The `--admin-email` and `--no-sample-data` help text says which flags belong to scripted installs.

- [#14667](https://github.com/spree/spree/pull/14667) [`53008b4`](https://github.com/spree/spree/commit/53008b4a30eeca633206e726f0303f1f8c0673d3) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Scaffold dashboards with the layout they grow into, and the packages their first import needs.

  A new dashboard app shipped four files and no structure to follow, so the first customization had nowhere obvious to go. Both starters now carry the layout the dashboard uses internally — `pages/`, `hooks/`, `tables/`, `schemas/` and `locales/`, one file per resource — documented in the README, with an `AGENTS.md` covering the conventions a coding agent cannot infer.

  They also gain `@spree/dashboard-core` and `@spree/dashboard-ui` as direct dependencies. Both were installed already but only as transitive ones, so under pnpm an import of either failed until you added it by hand.

## 3.0.1

### Patch Changes

- Fixed first-run setup failing partway through, and scaffolded both admin apps.

  Several failures could leave a new project unusable: minting the CLI's API key raised "Name has already been taken" on any re-run, so a setup interrupted for any reason could never be completed; Mailpit's ports were not probed like the web port, so another Spree project or a local mail catcher failed `docker compose up` with a raw Docker daemon error; sample data was loaded before first-run setup created an admin to own it, aborting the run; and a failed key mint reported that the stack was not running, sending operators after a stack that was running fine.

  Scaffolds also create `apps/seller-dashboard` alongside `apps/dashboard` (`spree add seller-dashboard` adds it to an existing project). The React Dashboard is the admin in Spree 6, so it is no longer opt-in behind a flag, and first-run setup no longer prompts for an admin email and password — the account is created on the dashboard's own setup screen, which the browser opens automatically.

## 3.0.0

### Major Changes

- [#14385](https://github.com/spree/spree/pull/14385) [`464df81`](https://github.com/spree/spree/commit/464df815f2b305b21c47ecaa722d35f52ae6a1f1) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Dropped the legacy Rails admin from the CLI.

  `spree_admin` is removed in Spree 6.0, so the CLI no longer references it:

  - `spree dev` and `spree eject` no longer compile the admin Tailwind stylesheet or start its watcher — the `spree:admin:tailwindcss:build` and `spree:admin:tailwindcss:watch` rake tasks went with the gem.
  - `spree dev`, `spree init` and `spree open` no longer point at `http://localhost:<port>/admin`, which now 404s. With a dashboard app present they open its Vite dev server; without one they open the store, and the summary card says to run `spree add dashboard`.

  Admin UI now ships as the React dashboard. Run it with `spree dev` (co-runs the dashboard dev server) or add it with `spree add dashboard`. Projects ejected before this release can delete the orphaned `backend/app/assets/builds/spree/admin/` directory.

- [#14431](https://github.com/spree/spree/pull/14431) [`aab4b5c`](https://github.com/spree/spree/commit/aab4b5ca517d2ef559a5ba292965d66bd2d6f38d) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - `spree init` asks who the admin is instead of seeding a known account.

  Spree 6.0 stops seeding `spree@example.com` / `spree123`, so the CLI no longer prints or assumes those credentials:

  - `spree init` prompts for an admin email and password, or takes `--admin-email` / `--admin-password`. Both are validated before Docker starts, rather than failing minutes into the run, and passing only one is rejected.
  - A non-interactive run without those flags (CI, a piped invocation) creates **no admin**. The seed prints a one-time setup link instead, and the summary card shows it — open it to create the first account in the dashboard. `--open` goes straight there.
  - Sample data is skipped on that path, since its import needs an admin to own it. Load it after setup with `spree sample-data`.
  - `spree dev` names the admin email `spree init` seeded; when no account was seeded it points at the setup link rather than guessing an address.
  - The exported `DEFAULT_ADMIN_EMAIL` and `DEFAULT_ADMIN_PASSWORD` constants are gone.

  Scripted installs that relied on the old credentials must now pass `--admin-email` and `--admin-password`.

### Minor Changes

- Added the marketplace Seller Panel to project scaffolding and deployment.

  `spree add seller-dashboard` scaffolds the panel into `apps/seller-dashboard/`, and `create-spree-app` now creates both admin apps. The CLI bundles the seller-panel starter template alongside the dashboard one, so the Spree starter's Docker image can bake both and serve the panel at `/sellers`.

### Patch Changes

- [#14417](https://github.com/spree/spree/pull/14417) [`7e35951`](https://github.com/spree/spree/commit/7e35951361a6cee7b735640b0228710928719fee) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Rich-text fields read as plain text plus HTML.

  Spree 6.0 stores rich text as sanitized HTML in plain text columns instead of Action Text. The write params are unchanged — `description` and `internal_note` still take the value, and that value is HTML.

  What changed is the read side:

  - `internal_note_html` is now readable on `Order`, and `internal_note` (plain text) on `Customer`. Previously the order serializer returned only plain text and the customer serializer only HTML; both now return the pair.
  - `description` returns tag-stripped plain text, with the markup under `description_html`. Hydrate an editor from `description_html`, not `description`.

  The field stores HTML, so send markup — a plain-text value with newlines in it renders as one run-on line.

- [#14376](https://github.com/spree/spree/pull/14376) [`a52a6da`](https://github.com/spree/spree/commit/a52a6da42f5c456e889f8bba12ee7194934289b1) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Admin API additions from the 6.0 core rewrite:

  - `deliveryMethods.rules` CRUD and `deliveryMethods.ruleTypes()` — delivery method eligibility rules (item total, weight).
  - `orders.discountCodes.create/delete` — apply and remove coupon codes on draft orders with the storefront's pending semantics.
  - `expand=cart` on orders returns the originating cart (new admin `Cart` type); the embedded promotion summaries moved from the `discounts` key to `applied_promotions` (the `discounts` name stays reserved for the typed money rows at `/orders/:id/discounts`).
  - Delivery methods accept `stock_location_ids` for pickup; delivery zones, delivery methods and stock locations are store-scoped.
  - `Order` gains `cart_id` and `coupon_code`; `DeliveryZone.members` requires `expand=members`.

## 2.4.9

### Patch Changes

- [#14357](https://github.com/spree/spree/pull/14357) [`f811d1e`](https://github.com/spree/spree/commit/f811d1ee5f604e24f86aa59be3317f87627fe3c7) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The bundled offline Admin API spec now documents the `stores` array on admin user responses, and the `searchable`, `sortable`, and `filter_key` fields on custom field definitions.

## 2.4.8

### Patch Changes

- [`61f85af`](https://github.com/spree/spree/commit/61f85af83531f3bf5f17aaf105f144b02336d73c) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - Auto-enable the storefront wholesale B2B portal on sample-data scaffolds: create-spree-app writes `SPREE_WHOLESALE_CHANNEL=wholesale` into the storefront `.env.local`, and setup output points at the portal (`/wholesale`) with the buyer-approval flow. The portal runs on the default publishable key — no extra key or backend changes involved.

## 2.4.7

### Patch Changes

- [#14347](https://github.com/spree/spree/pull/14347) [`b78071f`](https://github.com/spree/spree/commit/b78071f5ae3f985a07eeeaa4d24ab4a4bdff7e3c) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - All app-facing commands now fall back to a one-off container (`docker compose run --rm`) when the web container is not running, instead of failing on `docker compose exec`. Previously only `spree bundle`, `spree console`, `spree shell`, and `spree rspec` did this; the same behavior now covers `spree migrate` (+ `migrate:rollback`, `migrate:status`), `spree rails`, `spree rake`, `spree task`, `spree exec`, `spree routes`, `spree generate`, `spree seed`, `spree sample-data`, `spree user`, `spree api-key`, and `spree upgrade` — which no longer refuses to run while the stack is down. The one-off container cold-starts and health-waits postgres, so these commands work from a fully stopped stack. On the fallback path `spree migrate` collapses its two steps into a single invocation, paying the one-off container's cold Rails boot once.

## 2.4.6

### Patch Changes

- [#14339](https://github.com/spree/spree/pull/14339) [`b71e613`](https://github.com/spree/spree/commit/b71e61326289d7ef4038a4bd55f353569a242d52) Thanks [@damianlegawiec](https://github.com/damianlegawiec)! - The embedded dashboard-starter template now floats its `@spree/*` dependency ranges to the newest published release (floored at the versions the template was built against) instead of pinning the minor — scaffolded apps pick up new dashboard releases without waiting for a CLI release. The template also slims to `@spree/dashboard` + `@spree/admin-sdk`: `defineDashboardPlugin` is re-exported from `@spree/dashboard`, and `@spree/dashboard-core` / `@spree/dashboard-ui` are added by the app only when building custom pages.

## 2.4.5

### Patch Changes

- `spree build --production` is now a plain `docker build` from the project
  root: the updated spree-starter Dockerfile normalizes its own build context
  (detecting the `backend/` layout and a customized `apps/dashboard`), so the
  staged-copy and named-build-context machinery is gone, and what the CLI
  builds is byte-for-byte what Render/Railway build straight from the repo. A
  root `.dockerignore` is written when missing so the context stays lean.
  Pre-normalization Dockerfiles keep the old `backend/` context, with a
  warning when a dashboard would be left out.

- Handle the Solid Queue single-container compose layout: new spree-starter
  projects have no `worker` or `redis` services (jobs run inside Puma, stored
  in Postgres), so `spree dev`, `restart`, `build`, and `db:reset` now target
  the services the compose file actually defines instead of hard-coding
  `web worker` — Sidekiq-era projects keep working unchanged. `spree logs
worker` on a worker-less project explains the in-process model and streams
  web logs, pointing at the `/jobs` dashboard.

- Removed the `render.yaml` amendment from `spree add dashboard` — the
  starter's Blueprint now deploys the backend as a Docker service built from
  the repo root, which bakes `apps/dashboard` into the image by itself. The
  scaffolded dashboard also pins its package manager (`packageManager` +
  `pnpm-workspace.yaml` with `trustLockfile`) so image rebuilds don't break
  when pnpm changes install-policy defaults — pnpm 11's `minimumReleaseAge`
  re-validation fails any rebuild whose lockfile references day-old packages,
  including every Spree release day (`@spree/*` is exempted from the gate).

## 2.4.4

### Patch Changes

- Streamline the post-setup summary for projects with the React Dashboard.
  The dashboard's dev server is presented as THE admin — the
  `cd apps/dashboard && pnpm dev` command with the admin credentials and a
  dim pointer to the classic admin — instead of listing two admins where only
  the classic one carried credentials. The image-served `/dashboard` build
  stays a deployment detail in the docs. `spree dev` (and first-run setup)
  now co-runs the dashboard's Vite dev server with the Docker stack — one
  command brings up the whole dev environment, its output joins the stream
  with a `dashboard |` prefix, Ctrl+C stops everything, a dashboard crash
  warns without taking the API down, and `--open` waits for Vite and opens
  the URL it actually reports (ports auto-bump when 5173 is taken). `spree add dashboard` gains
  `--quiet` to skip its summary note when a wrapping tool (create-spree-app)
  prints its own. Projects without the dashboard keep the classic summary
  unchanged.

## 2.4.3

### Patch Changes

- Fix dashboard logins dying on CORS in scaffolded apps. `spree add
dashboard` wrote `VITE_SPREE_API_URL=http://localhost:<port>` into
  `apps/dashboard/.env.local` — but that variable is the SDK's switch to
  absolute cross-origin URLs (meant for production deploys on a different
  origin), so requests bypassed the Vite dev proxy and the browser blocked
  them (`localhost:5173` → `localhost:3000` is cross-origin; the auth cookie
  is `SameSite=Lax` on top). The scaffold now writes `VITE_API_PROXY_TARGET`
  (the proxy target — the SPA stays same-origin, the SDK stays on relative
  URLs), the dashboard template's Vite config reads it (via `loadEnv` — Vite
  doesn't load `.env` files into `process.env` for configs), and the CLI
  writes or repairs `.env.local` automatically: on scaffold, on every
  `spree dev` boot, and on a `spree add dashboard` re-run — covering fresh
  clones (the file is gitignored) and projects scaffolded by older CLI
  versions. Repair rewrites only the broken line; everything else in the
  file is preserved.

## 2.4.2

### Patch Changes

- `spree dev` on a project that was never set up now runs the full first-run
  flow automatically (pull fresh images, start services, seed the database,
  configure API keys) instead of a bare `docker compose up`. A bare `up` never
  pulls, so a mutable tag (`latest`) cached weeks ago by another project
  silently booted an old Spree whenever the first boot happened through
  `spree dev` — a `--no-start` scaffold, an interrupted create-spree-app run,
  or a fresh clone. A setup that was itself interrupted partway (e.g. Ctrl+C
  during the first image pull) is also detected and completed on the next
  `spree dev`, for projects scaffolded by create-spree-app 1.1.1+. The
  sample-data choice create-spree-app persists in `.env`
  (`SPREE_SAMPLE_DATA`) is honored, so a deferred first run keeps the answer
  given at scaffold time. Setup also installs `apps/storefront` and
  `apps/dashboard` dependencies when they're missing (a fresh clone, or a
  scaffold whose install step failed) — mirroring create-spree-app's per-app
  install steps — so every app is runnable with `pnpm dev` right after.
  Already-initialized projects are untouched: later boots never pull, dev
  stays offline-friendly, and upgrades stay explicit via `spree update`.

## 2.4.1

### Patch Changes

- Re-embed the dashboard-starter template against `@spree/dashboard` 0.10.1
  and `@spree/admin-sdk` ^0.6.0. 0.10.1 ships the Vite integration compiled to
  JS — registry installs of 0.10.0 failed the host build with
  `ERR_UNSUPPORTED_NODE_MODULES_TYPE_STRIPPING` when `vite.config.ts` imported
  `@spree/dashboard/vite` — and admin-sdk 0.5.0 lacks the Admin API endpoints
  and types the dashboard consumes (the 0.x caret in the previous template pin
  never resolves to 0.6.0). The `spree dashboard plugin` scaffold now pins
  `@spree/admin-sdk` ^0.6.0 as well.

## 2.4.0

### Minor Changes

- Add `spree add dashboard` — scaffolds the React Dashboard starter (Developer
  Preview), bundled inside the CLI with version pins matching the release, into
  `apps/dashboard/` of an existing project and points it at the project's API
  (`--template <path|git-url>` overrides the bundled copy). Also make
  `spree plugin new` fully non-interactive: every prompt has a flag
  (`--ruby-name`, `--module-name`, `--npm-scope`, `--author`, `--author-email`,
  `--license`, `-y`), with author details defaulting from git config.

## 2.3.9

### Patch Changes

- Add `spree shell` (alias: `spree bash`) — open an interactive bash shell inside the web container, the system-shell sibling of `spree console` (Rails) and `spree db:console` (psql). When the web container is down — a crash-looping stack is exactly when a shell is most useful — it falls back to a one-off container against the same volumes, with postgres cold-started and health-waited first.

## 2.3.8

### Patch Changes

- Add `spree rspec` — run the RSpec suite inside the web container without spelling out `spree bundle exec rspec`. Everything after `rspec` is forwarded verbatim (`spree rspec spec/models/spree/brand_spec.rb:15`, `spree rspec --format documentation`), `RAILS_ENV=test` is forced so tests always hit the test database, and when the stack is down the command falls back to a one-off container that cold-starts postgres first.

## 2.3.7

### Patch Changes

- Compile the admin dashboard stylesheet on ejected projects. Ejecting bind-mounts `./backend` over the image's precompiled `app/assets/builds`, and the dev stack never runs `assets:precompile`, so `spree/admin/application.css` was missing and every admin page 500'd. `spree eject` now compiles it, and `spree dev` compiles it if missing and then runs the Tailwind watcher so admin edits recompile live.

## 2.3.6

### Patch Changes

- Fix `spree --version` reporting a stale hardcoded `2.0.0` instead of the installed CLI version. The version is now read from the package's `package.json` at runtime, so `spree -V` and `npx spree -V` always match the release you have installed.

## 2.3.5

### Patch Changes

- Fix `spree db:reset` and `spree console` when the stack is down or already serving. `db:reset` now self-heals from any state: it stops the web + worker containers holding open Postgres connections (which a plain `DROP DATABASE` rejects), then runs the drop/create/migrate/seed chain in a one-off `docker compose run --rm web` container whose dependencies cold-start automatically — so a reset works whether the stack is up, partially up, or fully stopped, and a stale host DB client (TablePlus/psql on port 5433) blocking the drop now produces an actionable hint instead of a raw error. `spree console` falls back to a one-off container when web is down (mirroring `spree bundle`) instead of failing, and `spree db:console` guides you to start the stack when Postgres isn't running. Both new fallbacks refuse cleanly in monorepo edge projects, consistent with the other commands.

## 2.3.4

### Patch Changes

- Fix `spree upgrade` on create-spree-app projects. Running it from the `backend/` directory no longer fails on a missing `.env` — the CLI now resolves to the project root automatically. When the bundle is out of sync (e.g. an un-checked-out git gem source), it surfaces the real bundler error and points you at `spree bundle install` instead of a misleading "No Spree gems detected". And it now refuses early with a clear message when the stack is down or in a monorepo edge project, rather than failing deep in a Docker command.

## 2.3.3

### Patch Changes

- Fix an intermittent `failed to mkdir … file exists` error on the first `spree eject` / `spree dev` / `spree init` / `spree update` of a fresh project. On a cold `bundle_cache` volume the `web` and `worker` containers raced to populate it; the CLI now brings `web` up alone first so it seeds the volume uncontended before the rest of the stack starts.

## 2.3.2

### Patch Changes

- `spree api status` now shows the API key's live scopes fetched from the server instead of the stale snapshot saved at mint time. Falls back to the local snapshot (clearly labelled) when the server can't report scopes.

## 2.3.1

### Patch Changes

- Fix `spree api` product-create examples in the CLI help text and docs. A product's price lives on its variants, so the example now ships a `prices` array (for a simple product) instead of an unsupported top-level `price` scalar, and monetary amounts are quoted strings (`"29.99"`) to match the API's read/write format and preserve localized input.

## 2.3.0

### Minor Changes

- `spree init` now mints a read-only secret key and saves it to `.spree/credentials.json`, so `spree api` works immediately without a first-use minting round-trip. The setup summary shows both the Store API publishable key and the Admin API secret key.

## 2.2.1

### Patch Changes

- Fix `npm install` failing with `EUNSUPPORTEDPROTOCOL "workspace:"`. `@spree/admin-sdk` is bundled into the CLI at build time, so it's now a dev dependency — the published `package.json` no longer carries an unresolvable `workspace:` runtime dependency.

## 2.2.0

### Minor Changes

- New `spree api` and `spree auth` command groups — a generic Admin API client (`get`/`post`/`patch`/`delete`) built into the CLI:

  - `spree api get|post|patch|delete <path>` — generic verbs with Ransack `-q` filters, `--sort`/`--page`/`--limit`/`--expand`/`--fields`, and JSON bodies from inline/`@file`/stdin
  - `spree api endpoints` / `spree api schema` — offline schema introspection over a bundled OpenAPI snapshot, including each endpoint's required scope
  - `spree api status` — resolved credentials + server reachability
  - `spree auth login|status|logout|list` — named profiles in `~/.config/spree/config.json`
  - `spree completion bash|zsh|fish` — shell completion for resource paths, Ransack predicate stems, and scope names, resolved offline from the bundled spec
  - Zero-config credentials inside a project: a read-only key is minted via the dev stack on first use and stored in `.spree/credentials.json`. For other servers, `SPREE_API_KEY` is enough — the host defaults to `http://localhost:3000`; set `SPREE_BASE_URL` or save a profile for a remote store.

  Output is JSON: indented and colored in a terminal, compact and uncolored when piped (clean for `jq`).

  Works against any Spree 5.5+ instance.

- `spree api-key create` now supports scopes for secret keys via `--scopes` (comma-separated, e.g. `--scopes read_orders,write_products`) or an interactive prompt defaulting to `read_all`. Required against Spree 5.5+ servers, where secret keys must carry at least one scope.

## 2.1.2

### Patch Changes

- `spree generate controller` now forwards to the Rails `controller` generator instead of the non-existent `spree:controller`.

## 2.1.1

### Patch Changes

- `spree eject` now repairs dev compose files scaffolded with the broken `.:/rails` bind-mount and runs `db:prepare` after switching to the dev stack. The dev image bypasses the entrypoint that creates the database in the prebuilt image, so without this the ejected stack booted against a missing `spree_development` database.

## 2.1.0

### Minor Changes

- `spree dev` now runs the app in the foreground like every other dev server (`vite dev`, `bin/dev`): it streams web + worker logs and `Ctrl+C` stops them, while the database containers keep running for a fast next boot — `spree stop` remains the full shutdown. Previously `Ctrl+C` only detached from the logs and left everything running. Real compose failures (daemon down, port conflict, bad config) now exit with the underlying code instead of printing a clean shutdown message; a `Ctrl+C` stop still ends cleanly.

  Add `spree restart` — restarts `web` + `worker` in place (same image, same volumes, fresh Rails process). For `config/initializers` changes and anything Zeitwerk doesn't reload; it does not pick up Gemfile or compose changes.

  `spree bundle` now works when the stack is down: if the `web` container isn't running — for example after a `Gemfile.lock` change crash-loops the boot, which is exactly when bundler is needed — it runs bundler in a one-off container against the same `bundle_cache` volume instead of failing on `exec`.

  `spree dev` and `spree build` detect monorepo edge projects (`SPREE_PATH` in `.env`) and refuse with a pointer to the matching `pnpm server:*` script, instead of materializing the wrong compose config against the running edge stack.

  `spree migrate` prints a header for each step and a completion note — previously a fully up-to-date run produced no output at all, leaving no signal that anything ran.

  `spree upgrade`'s closing "Next steps" panel now includes the SDK side of the upgrade: when the project has the conventional `apps/storefront` consuming `@spree/sdk`, it names the currently-declared version and reminds you to bump it to the release matching the new Spree version.

- Add `spree generate`, `spree migrate` (+ `migrate:rollback`, `migrate:status`), `spree build`, `spree db:reset`, `spree db:console`, and `spree routes`. `spree generate` auto-prefixes `spree:` so `spree generate model Brand name:string` invokes the Spree generator. `spree db:reset` and `spree build --reset-bundle` are destructive and prompt by default; pass `--yes` to skip the prompt in CI. `spree build` targets the active `docker-compose.yml` (the same file `spree dev` runs) and refuses with a pointer to `spree eject` when it has no `build:` section; in monorepo edge projects it points at `pnpm server:build`.

  `spree eject` no longer runs a separate `docker compose build` step (the dev compose builds on first `up -d` automatically). Its description and post-eject hints now point at `spree bundle add` for gems and `spree build` for Dockerfile / `.ruby-version` changes.

- Add `spree exec`, `spree rails`, `spree bundle`, `spree rake`, and `spree task` as generic passthrough commands so any Rails / bundler / rake invocation is reachable through `spree` without `docker compose exec` incantations. `spree task <name>` auto-prefixes `spree:` to save the namespace prefix on the common path. `spree console` is rewired onto the same helper.

- Add `spree upgrade` — sequencer around the dev upgrade flow. Runs `bundle update`, applies pending migrations, then delegates to `bin/rake spree:upgrade` (which executes the version-specific data backfills from a manifest shipped inside `spree_core`). On production, only the rake task runs — your deploy pipeline handles `bundle install` and `db:migrate`. Flags `--plan`, `--step <id>`, `--to <version>`, `--yes` map to env vars (`DRY_RUN`, `STEP`, `TO`) on the rake task so the same arguments work on both surfaces.

### Patch Changes

- Run `spree:search:reindex` during `spree init` after sample data is loaded. This initializes the Meilisearch search index so product search works immediately after setup.

## 2.0.0

### Major Release

Stable release of `@spree/cli` for Spree Commerce 5.4.0. Docker-based project management CLI with `spree init`, `spree start`, `spree stop`, `spree eject`, and `spree update` commands.

## 2.0.0-beta.7

### Patch Changes

- Run `spree:search:reindex` during `spree init` after sample data is loaded. This initializes the Meilisearch search index so product search works immediately after setup.

## 2.0.0-beta.6

### Minor Changes

- Add `spree eject` command to switch from prebuilt Docker image to building from local `backend/` directory. Also update port detection to read `SPREE_PORT` from `.env`.

## 2.0.0-beta.5

### Patch Changes

- Automatically update storefront `.env.local` with the real API key during `spree init`

## 2.0.0-beta.4

### Patch Changes

- Pull latest Docker image during `spree init` to ensure fresh setups always use the newest version
- Show Docker pull progress output during `spree init` and `spree update` instead of a spinner
