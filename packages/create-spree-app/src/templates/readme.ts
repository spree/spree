import {
  DASHBOARD_PORT,
  PNPM_VERSION,
  SELLER_DASHBOARD_PORT,
  STOREFRONT_PORT,
} from '../constants.js'
import type { PackageManager } from '../types.js'
import { globalAddCommand, PNPM_INSTALL_COMMANDS, runCommand, storefrontPm } from '../utils.js'

/**
 * README for a generated project. Commands are rendered for the scaffold's
 * package manager `pm` (default pnpm, matching detection) — except inside
 * `apps/storefront/`, where the pnpm-pinned template forces pnpm for yarn
 * scaffolds (see {@link storefrontPm}).
 */
export function readmeContent(
  name: string,
  hasStorefront: boolean,
  port: number,
  hasDashboard = false,
  pm: PackageManager = 'pnpm',
  hasSellerDashboard = hasDashboard,
): string {
  const run = runCommand(pm)
  let content = `# ${name}

A [Spree Commerce](https://spreecommerce.org) project.

## Getting Started

### Prerequisites

- [Docker](https://docs.docker.com/get-docker/) installed and running${pm === 'pnpm' ? pnpmPrerequisite() : pm === 'yarn' && hasStorefront ? storefrontPnpmPrerequisite() : ''}

### Start the Spree API

\`\`\`bash
cd ${name}
${run} spree dev
\`\`\`

The first run completes setup automatically — it pulls the latest Spree image,
seeds the database, and configures API keys.

Wait for the services to be healthy, then open:

${
  hasDashboard
    ? `- **Admin Dashboard:** http://localhost:${DASHBOARD_PORT} — started automatically by \`spree dev\`
  - The first run opens a setup link where you create the admin account`
    : `- **Admin Dashboard:** http://localhost:${port}/dashboard — run \`${run} spree add dashboard\` to get your own copy to customize`
}${
  hasSellerDashboard
    ? `
- **Seller Panel (marketplace):** http://localhost:${SELLER_DASHBOARD_PORT} — run it with \`cd apps/seller-dashboard && ${pm} run dev\``
    : ''
}
- **Store API:** http://localhost:${port}/api/v3/store
`

  if (hasStorefront) {
    content += `
### Start the storefront

Dependencies are already installed during setup — just start it:

\`\`\`bash
cd apps/storefront
${storefrontPm(pm)} run dev
\`\`\`

Open http://localhost:${STOREFRONT_PORT}
`
  }

  if (hasDashboard) {
    content += `
### The Admin Dashboard

\`apps/dashboard/\` is your admin — a customizable React SPA (plugins, your
own pages, table tweaks) with live reload. \`spree dev\` starts it
automatically alongside the API; to run it on its own:

\`\`\`bash
cd apps/dashboard
${pm} run dev
\`\`\`

Open http://localhost:${DASHBOARD_PORT} and sign in with the admin email and
password you chose during the first run.

When you deploy, the production image builds your dashboard and serves it at
\`/dashboard\` on the same origin as the API (\`${run} spree build --production\`).

To learn how to add pages, tweak tables, or build plugins, see the
[Admin Dashboard docs](https://spreecommerce.org/docs/developer/dashboard/overview).
`
  }

  content += `
## Customizing the Spree API

The \`server/\` directory is the Spree API — a full Rails application serving the Store and Admin APIs (plus background jobs and transactional emails) that your storefront and dashboard talk to. By default, the project runs it from a prebuilt Docker image. To switch to building from your local copy:

\`\`\`bash
${run} spree eject
\`\`\`

This rebuilds the Docker image from \`server/\` and restarts services. You can then:

- **Customize the API** by editing the files in \`server/\`
- **Add extensions** with \`spree add <extension>\`
- **Add new resources** with \`spree generate model <name> <attributes>\`

## Spree CLI

This project uses [\`@spree/cli\`](https://spreecommerce.org/docs/developer/cli/installation) to manage the Spree API.

### Services

| Command | Description |
|---------|-------------|
| \`spree dev\` | Run the app in the foreground — streams logs, Ctrl+C stops it. First run completes setup automatically |
| \`spree stop\` | Stop the API services |
| \`spree upgrade\` | Upgrade Spree — the server, database and \`@spree/*\` packages |
| \`spree eject\` | Switch from prebuilt image to building from \`server/\` |
| \`spree build --production\` | Build the production image — includes \`apps/dashboard\` when present |
| \`spree logs\` | View web server logs |
| \`spree logs worker\` | View background jobs logs |
| \`spree console\` | Open an interactive backend console |

### Data

| Command | Description |
|---------|-------------|
| \`spree migrate\` | Install pending Spree migrations, then run them along with your own |
| \`spree seed\` | Seed the database |
| \`spree sample-data\` | Load sample products, categories, images |

### Users & API Keys

| Command | Description |
|---------|-------------|
| \`spree user create\` | Create an admin user |
| \`spree api-key create\` | Create a publishable or secret API key |
| \`spree api-key list\` | List all API keys |
| \`spree api-key revoke <id>\` | Revoke an API key (ID from \`api-key list\`) |

### Generators

| Command | Description |
|---------|-------------|
| \`spree generate model Brand name:string slug:string:uniq\` | Generate a new database model |
| \`spree generate api_resource Brand name:string slug:string:uniq\` | Generate a new Spree API resource |
| \`spree generate subscriber OmsOrderSync order.placed\` | Generate a new event subscriber |
| \`spree generate migration AddPositionToSpreeBrands position:integer\` | Generate a new database migration |

### Admin API

Project setup mints a read-only secret key into \`.spree/credentials.json\` (gitignored), so the Admin API client works out of the box. If you skipped the setup step, \`spree api\` mints the key on first use instead:

\`\`\`bash
${run} spree api get products
${run} spree api get "orders?q[status_eq]=complete"
${run} spree api endpoints          # list endpoints + required scopes
${run} spree api status             # show resolved credentials + server reachability
\`\`\`

The pre-configured key is read-only. To write, create a scoped secret key and pass it via \`SPREE_API_KEY\`:

\`\`\`bash
${run} spree api-key create --scopes write_products
SPREE_API_KEY=sk_... ${run} spree api post products --data '{"name":"New product","prices":[{"currency":"USD","amount":"29.99"}]}'
\`\`\`

| Command | Description |
|---------|-------------|
| \`spree api get/post/patch/delete <path>\` | Call the Admin API directly |
| \`spree api endpoints\` | List Admin API endpoints with required scopes |
| \`spree auth login --profile <name>\` | Save named credentials for a remote store |

> **Running \`spree\` directly.** The commands above use \`${run}\` because \`@spree/cli\` is a local project dependency. You can also run any of the package scripts (e.g. \`${pm} run api -- get products\`), or install the CLI globally for a bare \`spree\` command:
>
> \`\`\`bash
> ${globalAddCommand(pm)} @spree/cli
> spree api get products
> \`\`\`

## Learn More

- [Spree Documentation](https://spreecommerce.org/docs)
- [Spree Discord](https://discord.spreecommerce.org)
- [Store API Reference](https://spreecommerce.org/docs/api-reference/store-api/introduction)
- [Admin API Reference](https://spreecommerce.org/docs/api-reference/admin-api/introduction)
- [CLI Reference](https://spreecommerce.org/docs/developer/cli/commands)
- [Spree GitHub](https://github.com/spree/spree)
`

  return content
}

/**
 * pnpm is optional: the README is read on machines other than the one that
 * ran the scaffold, so it names the `npx` fallback for the pinned release (the
 * `packageManager` field) instead of assuming pnpm is installed.
 */
function pnpmInstallHint(): string {
  const [npx, curl] = PNPM_INSTALL_COMMANDS
  return `To install it for good, run \`${npx}\` (needs Node.js 22.13+) or \`${curl}\`.`
}

function pnpmPrerequisite(): string {
  return `
- [pnpm](https://pnpm.io) ${PNPM_VERSION}, the version \`package.json\` pins — optional. Without it, type
  \`npx pnpm@${PNPM_VERSION}\` wherever this README says \`pnpm\` (e.g. \`npx pnpm@${PNPM_VERSION} spree dev\`).
  ${pnpmInstallHint()}`
}

// Yarn projects: the root stays on Yarn, but the storefront template pins pnpm.
function storefrontPnpmPrerequisite(): string {
  return `
- [pnpm](https://pnpm.io) ${PNPM_VERSION}, for the storefront only (\`apps/storefront/package.json\` pins it) — optional.
  Without it, type \`npx pnpm@${PNPM_VERSION}\` wherever this README says \`pnpm\` in \`apps/storefront\`
  (e.g. \`npx pnpm@${PNPM_VERSION} run dev\`). ${pnpmInstallHint()}`
}
