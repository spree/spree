import { PNPM_VERSION } from '../constants.js'
import type { PackageManager } from '../types.js'
import { runCommand } from '../utils.js'

/**
 * Root AGENTS.md for a generated project — the one instruction file every
 * agent reads, Claude Code included. Command examples are rendered for
 * the scaffold's package manager `pm` (default pnpm, matching detection).
 */
export function agentsMdContent(
  hasStorefront: boolean,
  hasDashboard = false,
  pm: PackageManager = 'pnpm',
  hasSellerDashboard = hasDashboard,
): string {
  const spree = `${runCommand(pm)} spree`
  const lines = [
    '# Spree Commerce Project',
    '',
    'Instructions for coding agents. This is the only agent instruction file in this project.',
    '',
    '## Project Structure',
    '',
    '| Directory | Description | Agent instructions |',
    '|-----------|-------------|--------------------|',
    '| `server/` | The Spree API — a Rails application | `server/AGENTS.md` |',
  ]

  if (hasDashboard) {
    lines.push('| `apps/dashboard/` | Admin Dashboard — React SPA | `apps/dashboard/AGENTS.md` |')
  }

  if (hasSellerDashboard) {
    lines.push(
      '| `apps/seller-dashboard/` | Seller Panel — marketplace seller SPA | `apps/seller-dashboard/AGENTS.md` |',
    )
  }

  if (hasStorefront) {
    lines.push('| `apps/storefront/` | Next.js storefront | `apps/storefront/AGENTS.md` |')
  }

  lines.push(
    '',
    'Read the instructions for the directory you are working in before changing anything there.',
    '',
    '## Run everything through the Spree CLI',
    '',
    'The Spree API, its database and its background jobs run in Docker containers managed by',
    'the Spree CLI (`@spree/cli`, installed in this directory). The CLI is the only supported',
    'way to run commands against the API.',
    '',
    `- Run it from this directory as \`${spree} <command>\`.`,
    ...(pm === 'pnpm'
      ? [
          `  If \`pnpm\` is not installed, use \`npx pnpm@${PNPM_VERSION}\` in its place (the version \`package.json\` pins),`,
          `  e.g. \`npx pnpm@${PNPM_VERSION} spree <command>\` — and the same in every \`pnpm\` command below.`,
        ]
      : []),
    '- **Never run `bin/rails`, `bin/rake`, `rake`, `bundle`, `rspec`, `bin/setup`, `bin/dev`, `ruby` or `rails` directly** —',
    '  not on the host and not through `docker compose exec`. They run against the wrong Ruby, the',
    '  wrong database, or no database at all.',
    '- **Never call `docker compose` directly.** The CLI picks the right compose files and environment.',
    `- **Don't use the \`package.json\` scripts in this directory** (\`${pm} run dev\`, \`${pm} run console\`, …).`,
    '  They are shortcuts for humans that wrap the CLI — call the CLI command itself.',
    `- When no dedicated command exists, fall back to \`${spree} task <task>\` for a \`spree:\` rake task, or`,
    `  \`${spree} exec <command>\` (\`${spree} exec bin/rails <args>\`, \`${spree} exec bin/rake <task>\`), which run`,
    '  inside the container.',
    '',
    'The apps under `apps/` are ordinary JavaScript projects with their own tooling — inside them,',
    'follow their own instructions.',
    '',
    '```bash',
    `${spree} dev --no-open          # start the stack in the foreground (the developer usually has it running)`,
    `${spree} stop                   # stop it`,
    `${spree} restart                # reload after initializer changes`,
    `${spree} logs                   # API logs`,
    `${spree} console                # Rails console`,
    `${spree} migrate                # run pending migrations`,
    `${spree} generate <generator>   # Rails and Spree generators`,
    `${spree} add <extension>        # install an extension end to end (stripe, paypal, avatax, …)`,
    `${spree} add --gem <gem>        # add any other gem`,
    `${spree} test [path]            # run tests against the test database`,
    `${spree} api endpoints          # list API endpoints (\`${spree} exec bin/rails routes\` for Rails routes)`,
    `${spree} --help                 # every command`,
    '```',
    '',
    '`server/AGENTS.md` maps every Rails command to its CLI equivalent.',
    '',
    `Never run \`${spree} db:reset\` or \`${spree} eject\` without asking the developer first. Commands that`,
    'need an ejected project ask before ejecting; with no terminal they stop and print the `--yes` command',
    'to run once the developer agrees. Edits you make by hand in `server/` take effect only in an ejected',
    'project, which is one whose `docker-compose.yml` mounts `./server:/rails`.',
    '',
    'Spree publishes its Docker images only at `ghcr.io/spree` (`ghcr.io/spree/spree`, `ghcr.io/spree/spree-base`).',
    'Always write the registry host. Nothing on Docker Hub is official: `spree/...` and `spreecommerce/...` there',
    'are not maintained by Spree.',
    '',
    'The project builds on the Spree base image (`ghcr.io/spree/spree-base:6`), which Spree rebuilds every week',
    `with operating system, Ruby and Node.js fixes. Docker keeps using its cached copy until it pulls: \`${spree} build\``,
    'pulls the newer one for development, and production images are built with `docker build --pull` (or',
    `\`${spree} build --production\`). When \`${spree} dev\` reports a newer base image, tell the developer.`,
    '',
    '## Querying the Admin API',
    '',
    'Project setup mints a read-only secret key into `.spree/credentials.json`',
    '(gitignored) — and `spree api` mints it on first use if setup was skipped —',
    'so the Admin API client works without further configuration. Use it to',
    'inspect live data instead of guessing at the schema:',
    '',
    '```bash',
    `${spree} api get products                      # list products`,
    `${spree} api get orders -q status_eq=placed    # Ransack filters`,
    `${spree} api endpoints                         # every endpoint + its required scope`,
    `${spree} api schema "POST /products"           # request/response schema for an operation`,
    '```',
    '',
    'The default key is read-only. For writes, create a scoped key and pass it via',
    `\`SPREE_API_KEY\`: \`${spree} api-key create --name "Agent writes" --type secret --scopes write_products\`, then`,
    `\`SPREE_API_KEY=sk_... ${spree} api post products --data '{"name":"New product","prices":[{"currency":"USD","amount":"29.99"}]}'\`.`,
    '',
    '## Spree Documentation',
    '',
    'The developer documentation for the Spree version this project runs is installed locally as',
    'Markdown, by the `@spree/docs` package in `package.json` (it carries the Spree version, and',
    `\`${spree} upgrade\` moves it with the server). Read it before writing Spree code. Spree 6 differs`,
    'from the Spree 4 and 5 code you may remember, and the online docs can be ahead of this project:',
    '',
    '```',
    'node_modules/@spree/docs/dist/',
    '├── developer/',
    '│   ├── core-concepts/     # Products, orders, payments, inventory, etc.',
    '│   ├── customization/     # Events, workflow hooks, dependencies, extensions',
    '│   ├── cli/               # Every Spree CLI command',
    '│   ├── dashboard/         # Admin Dashboard: customization, recipes, plugins',
    '│   ├── storefront/        # Storefront building guides',
    '│   ├── sdk/               # TypeScript SDK documentation',
    '│   └── tutorial/          # Step-by-step tutorials',
    '├── api-reference/',
    '│   ├── store-api/         # Store API v3 guides',
    '│   ├── admin-api/         # Admin API v3 guides',
    '│   ├── store.yaml         # Store API OpenAPI spec (endpoints, params, schemas)',
    '│   └── admin.yaml         # Admin API OpenAPI spec',
    '├── integrations/          # Stripe, Meilisearch, etc.',
    '└── CHANGELOG.md           # What each Spree release changed, newest first',
    '```',
    '',
    `\`${spree} docs <words>\` searches the Markdown pages and prints the matching ones, offline (\`--json\` for JSON).`,
    `It does not search the \`.yaml\` specs: read those for endpoints and schemas, or run \`${spree} api schema "POST /orders"\``,
    'for one Admin API operation.',
    '',
    `The \`@spree/docs\` range spans the Spree major, so check \`${spree} info\` first: when its`,
    "`@spree/docs` version differs from the server's Spree version, the running server wins. Otherwise,",
    'when these files and anything else disagree, these files are right for this project.',
    `\`${spree} info\` needs Spree 6.0.4 or newer on the server; on an older server, read the`,
    `version from \`${spree} exec bundle list\` (the \`spree_core\` line) instead.`,
    '',
    '## Spree agent skills',
    '',
    'The official Spree skills cover API conventions, the data model, events, testing,',
    'security, deployment, the Admin Dashboard and the storefront. They are installed in',
    '`.agents/skills/` from the release of `spree/agent-skills` written for this Spree version,',
    `which \`skills-lock.json\` records; \`${spree} upgrade\` moves them with the server. If`,
    `\`.agents/skills/\` is missing, install them with \`${spree} add ai --no-mcp\`.`,
    '',
  )

  return lines.join('\n')
}
