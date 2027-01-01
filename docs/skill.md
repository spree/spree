---
name: spreecommerce
description: Build, customize and operate a Spree Commerce store. Use when scaffolding a Spree project, calling the Store, Admin or Seller REST APIs or their TypeScript SDKs, building a storefront or checkout, managing products, orders, stock or webhooks, extending the backend with hooks, events and providers, or connecting an AI agent to a store or to the docs through MCP.
license: CC-BY-4.0
compatibility: A local project needs Node.js, Git and Docker. The Spree CLI and a hosted sandbox are enough to explore the Admin API.
metadata:
  author: spree
  version: "2.0"
---

# Spree Commerce

Spree is an open-source headless commerce platform. The core is BSD 3-Clause; the TypeScript packages and the newer gems, such as the providers and the MCP server, are MIT. The backend runs as a Docker image (`ghcr.io/spree/spree`) and exposes three REST APIs with OpenAPI specs and TypeScript SDKs. A React admin dashboard, a seller panel for marketplaces and a Next.js storefront sit on top of those APIs.

**Spree 6 is the current version, and it differs greatly from Spree 4 and 5.**

- **Fully headless.** A React admin dashboard and a Next.js storefront sit on REST APIs, with a Node CLI and TypeScript SDKs. Spree is no longer a monolithic, full-stack Rails application.
- **The backend runs in Docker.** Spree offers a prebuilt image, `ghcr.io/spree/spree`. You pull it and run it; there is no backend to build first.
- **A TypeScript and Ruby project.** The backend is Ruby; the dashboard, storefront, SDKs and CLI are TypeScript. A TypeScript developer can customize the React dashboard, handle typed webhook events and build on the SDKs without writing Ruby.
- **Marketplace and B2B are built in**, in the open-source core.
- **Most code and tutorials written for older versions do not work.** Read the docs before writing code. The full list of differences is in [Spree 6 compared with Spree 4 and 5](https://spreecommerce.org/docs/developer/upgrades/spree-6-vs-older-versions.md); a summary is [below](#spree-6-compared-with-older-versions).

Pages with `/v5/` in their URL describe Spree 5. API v2 (`/api/v2`, the Storefront and Platform APIs) is archived: Spree 6 answers it with `410 Gone`, so never build on it.

## Read the docs first

| Source | Use it for |
|---|---|
| [`/docs/llms.txt`](https://spreecommerce.org/docs/llms.txt) | The index of every page |
| Any docs URL with `.md` appended | One page as Markdown |
| `node_modules/@spree/docs/dist/` | The docs for the version a project runs, offline. Installed by `create-spree-app` |
| `spree api endpoints` and `spree api schema "POST /products"` | Admin API endpoints, scopes and request shapes, offline |
| Docs MCP server at `https://spreecommerce.org/docs/mcp` | Searching the latest published docs |

The OpenAPI specs are at `/docs/api-reference/store.yaml`, `admin.yaml` and `seller.yaml`.

## Built for AI agents

Spree ships tooling for two jobs: an agent that writes code for a Spree project, and an agent that runs a live store.

### Writing code with an agent

Set everything up with one command in a `create-spree-app` project. New projects offer it during setup.

```bash
spree add ai
```

It installs the agent skills and connects the docs MCP server for Claude Code, Cursor and VS Code. It writes `.agents/skills/`, `.mcp.json`, `.cursor/mcp.json` and `.vscode/mcp.json`. Commit them so the whole team works the same way.

| Tool | What it gives an agent |
|---|---|
| [Agent skills](https://github.com/spree/agent-skills) | 39 skills, loaded on demand: conventions, the customization decision tree, the v3 APIs, generators, SDKs, the dashboard and upgrades. They work in Claude Code, Codex, Cursor, Copilot and 60+ other tools. Outside a scaffolded project: `npx skills add spree/agent-skills` |
| Claude Code plugin | The skills plus `/spree:doctor`, `/spree:audit-upgrade` and two safety hooks that block destructive database commands and flag hardcoded secrets. Install with `/plugin marketplace add spree/agent-skills`, then `/plugin install spree@spree`. Use the plugin or the skills install, not both |
| Docs MCP server | Search and read the latest docs: `claude mcp add --transport http spree-docs https://spreecommerce.org/docs/mcp` |
| `AGENTS.md` | Generated in every scaffolded project. It tells an agent where the local docs are and to run every command through the Spree CLI |
| `@spree/docs` | The docs and OpenAPI specs for the installed version, as local Markdown |
| `spree api` | The Admin API from a terminal. It needs no setup in a local project, prints JSON, and describes endpoints and request shapes offline |

The skills cover conventions, customization patterns and upgrades in more depth than this file. Use them when they are installed.

### Running a store with an agent

Every new store hosts an MCP server for its back office, the Admin MCP server:

```text
https://your-store.com/api/v3/admin/mcp
```

- **Connect.** Register the assistant in the dashboard under **Settings → AI Agents**, then paste the address into Claude, ChatGPT, Cursor or any MCP client. A person signs in and approves what the assistant may do. An older store adds the server with `spree add mcp`.
- **Permissions.** An assistant acts for the person who connected it and never gets more than that person has. It is only shown the tools that were approved. Revoke access under **Settings → AI Agents**.
- **Tools.** Start with `describe_resource` to learn what exists, then `search_resources` and `get_resource`. Use `describe_reporting` and `query_report` for numbers. Write with `create_resource`, `update_resource` and `delete_resource`. Each action has its own tool, such as `orders_cancel` or `payments_capture`. The server has around 100 tools, and a write asks the client to confirm first.
- **Never offered.** API keys, integrations and webhooks; roles and staff accounts; gift card and discount codes; erasing a customer.
- **No person to sign in?** A script or a scheduled job uses an API key with the Admin API or `spree api`. The MCP server does not accept an API key.
- **Your own tools.** Every documented Admin API action in your application or an extension becomes a tool, with the same permission checks.
- **Shoppers' assistants.** A second server speaks the Universal Commerce Protocol, with prices in minor units: `search_catalog`, `lookup_catalog` and `get_product`, then `create_cart` and `create_checkout`, and `get_order`. A checkout that is `ready_for_complete` is paid with `complete_checkout`, once a payment method has agent payments turned on; otherwise it answers with a `continue_url`, where the shopper pays on the storefront. The storefront runs it at `/mcp` with the `@spree/mcp` package (`createStoreMcpHandler({ client, getCallerAddress })`), which reads the Store API with the storefront's server-side publishable key; an assistant never holds a Spree key. `buildUcpProfile({ client })` builds the profile the storefront serves at `/.well-known/ucp`, naming the storefront's `/mcp`. `serveUcpOrder`, mounted at `POST /mcp/orders`, lets the Spree API report an order's changes to the assistant it began in. See [Store MCP Server](https://spreecommerce.org/docs/developer/mcp/store.md).

## Start a project

```bash
npx create-spree-app@latest my-store
cd my-store
spree dev
```

No local setup? A [free sandbox](https://console.spree.sh) is a hosted store with the dashboard and APIs.

```text
my-store/
├── server/               # The Spree API: a Rails app. Your Ruby code goes here, after `spree eject`
├── apps/dashboard/       # Admin dashboard (Vite + React). Extend it in src/plugins.ts
├── apps/seller-dashboard/ # Seller panel, for marketplaces
├── apps/storefront/      # Next.js storefront
├── .env                  # Secrets, port, Spree version
└── docker-compose.yml    # Spree backend, Postgres, Meilisearch
```

Local addresses:

- **API:** `http://localhost:3000` (`/api/v3/store`, `/api/v3/admin`, `/api/v3/seller`).
- **Admin dashboard:** `http://localhost:5173`.
- **Storefront:** `http://localhost:3001`, after `pnpm dev` in `apps/storefront`.

No admin account exists by default. The first `spree dev` opens a setup link; print it again with `spree task setup:token`.

## Spree CLI

Run every backend command through the CLI. It runs them inside the Docker stack.

| Command | Purpose |
|---|---|
| `spree dev` / `spree stop` / `spree restart` | Run the project |
| `spree api get /products -q status_eq=active --limit 10` | Read from the Admin API |
| `spree api post /products -d '{...}'` | Write to the Admin API. Also `patch` and `delete` |
| `spree api endpoints --search refund` | Find an endpoint |
| `spree api-key create --type secret --scopes write_products` | Create an API key |
| `spree generate subscriber OrderPlaced order.placed` | Generate code. Also `model`, `api_resource`, `migration` |
| `spree migrate` / `spree test` / `spree console` / `spree logs` | Database, tests, Rails console, logs |
| `spree add stripe` | Install an extension |
| `spree upgrade` | Upgrade Spree on your machine. After the deploy, run it again in the production container (an image on the Spree base image) to run the data backfills there |

Inside a project, `spree api` creates a **read-only** key on first use. A write needs a key you create yourself, passed as `SPREE_API_KEY=sk_xxx`.

## APIs and authentication

| API | Base path | SDK | Key |
|---|---|---|---|
| Store API: storefronts, apps, checkout | `/api/v3/store` | `@spree/sdk` | Publishable, `pk_xxx`. Safe in a browser |
| Admin API: catalog, orders, settings | `/api/v3/admin` | `@spree/admin-sdk` | Secret, `sk_xxx`, limited to its scopes. Server only |
| Seller API: marketplace seller panel | `/api/v3/seller` | `@spree/seller-sdk` | None. A signed-in seller's JWT |

- Store and Admin API requests send the key in `X-Spree-Api-Key`.
- A signed-in customer or staff member also sends `Authorization: Bearer <jwt>`.
- A guest cart also sends its token in `X-Spree-Token`.
- Seller API requests send `Authorization: Bearer <jwt>` and `X-Spree-Seller-Id`, and no API key.
- Secret keys carry scopes such as `read_orders` or `write_products`. `read_all` reads everything; `write_all` is full admin.

## Conventions

- **IDs are prefixed strings** (`prod_86Rf07xd4z`). Pass them as they are. Never parse them or cast them to numbers.
- **Money is a decimal string** (`"29.99"`), never a number. Use the SDK helpers `formatMoney`, `sumMoney` and `multiplyMoney`. The Store API's `display_*` fields are deprecated and are removed in Spree 6.5. The Admin and Seller APIs do not return them.
- **Request bodies are flat JSON**, with no root key.
- **Filtering uses Ransack** in the `q` parameter: `q[name_cont]=shirt`, `q[status_eq]=active`. Sort with `sort=-created_at`.
- **Responses are lean.** Ask for relations with `expand=variants,media`.
- **Errors carry a machine-readable `code`** beside the message.

## Common tasks

### Create a product with a price and stock

```bash
spree api post /products -d '{
  "name": "Premium T-Shirt",
  "status": "active",
  "variants": [{
    "sku": "TSHIRT-S-NAVY",
    "options": [{ "name": "size", "value": "Small" }],
    "prices": [{ "currency": "USD", "amount": "29.99" }]
  }]
}'
```

A product with no options takes `prices` directly and no `variants`. Product `status` is `draft`, `active` or `archived`.

Stock is held per variant and stock location. Change one level by its ID:

```bash
spree api get '/stock_levels?q[stock_location_id_eq]=sloc_xxx'
spree api patch /stock_levels/sl_xxx -d '{"count_on_hand": 150}'
```

### Build a cart and check out

```typescript
import { createClient } from '@spree/sdk'

const client = createClient({ baseUrl: 'http://localhost:3000', publishableKey: 'pk_xxx' })

const cart = await client.carts.create()
const options = { spreeToken: cart.token }

await client.carts.items.create(cart.id, { variant_id: 'var_abc123', quantity: 2 }, options)
await client.carts.update(cart.id, { email: 'john@example.com', shipping_address: { /* ... */ } }, options)

// Choose a delivery rate for each fulfillment.
const { fulfillments } = await client.carts.get(cart.id, {}, options)
await client.carts.fulfillments.update(cart.id, fulfillments[0].id, { selected_delivery_rate_id: 'rate_xxx' }, options)

// Take payment. With a provider such as Stripe, confirm the session with their SDK first.
const session = await client.carts.paymentSessions.create(cart.id, { payment_method_id: 'pm_xxx' }, options)
await client.carts.paymentSessions.complete(cart.id, session.id, undefined, options)

const order = await client.carts.complete(cart.id, options)
```

A cart reports what it still needs in `requirements`, and where it stands in `current_step` and `completed_steps`. Checkout is not a state machine: write the fields in any order, then complete the cart. Completing a cart creates the order.

### React to an order being placed

- **An external system:** use a webhook. Create the endpoint in the dashboard under **Settings → Webhooks** or through the Admin API, and save the `secret_key` from the create response; it is shown once. Verify each delivery with `constructWebhookEvent` from `@spree/sdk/webhooks`.
- **Code inside Spree:** use a subscriber. The generator writes the class and registers it. Run `spree eject` first: the prebuilt image does not load files from `server/`.

```bash
spree generate subscriber OrderPlaced order.placed
```

```ruby
# server/app/subscribers/order_placed_subscriber.rb
class OrderPlacedSubscriber < Spree::Subscriber
  subscribes_to 'order.placed'

  def handle(event)
    order = Spree::Order.find_by_prefix_id(event.payload['id'])
    return unless order

    WarehouseClient.new.submit(order)
  end
end
```

### Require something at checkout

To ask every shopper for a value, create an `order` custom field with `storefront_visible`, `storefront_writable` and `validations: { required: true }`. No code is needed.

To require it only sometimes, leave the field optional and add a rule:

```ruby
# server/config/initializers/spree.rb
Spree::Checkout::Registry.add_requirement(
  step: :address,
  field: 'checkout.vat_number',
  code: 'custom_field_required',
  applicable: ->(cart) { cart.b2b? },
  satisfied: ->(cart) { cart.has_custom_field?('checkout.vat_number') }
)
```

The cart reports the requirement until the storefront writes the value in `custom_fields` on the cart. The message comes from the field's label. For any other check, use a `code:` of your own and put its text at `spree.checkout_requirements.<code>` in your locale files. (Spree 6.1 has no `code:` and needs a `message:` string.) Like all Ruby code in `server/`, this needs `spree eject` first. For a step with its own storefront section, follow https://spreecommerce.org/docs/developer/how-to/custom-checkout-requirement.md.

## Customize in this order

Start at the top. Move down only when the simpler option does not fit.

| Need | Use |
|---|---|
| Currency, markets, delivery zones, languages | Store settings in the dashboard |
| Limits, expiries, hosting | Environment variables |
| Your own data on products, orders or customers | Custom fields |
| Run logic inside checkout, cancellation or refunds, or block them | Workflow hooks: `Spree.hooks.register('carts.complete.validate')` |
| React after something happened | Events and subscribers |
| Add or reorder checkout steps | Checkout registry |
| Swap tax, delivery rates, search or fulfillment | Providers |
| Notify an external service | Webhooks |
| Add associations, validations or methods to core models | Model extensions: `Spree.model_extensions.add('Spree::Product', 'MyApp::ProductExtensions')` |
| Replace a whole workflow, service or serializer | Dependencies, as a last resort |
| Change what an existing Spree method does | Decorators, as a last resort |
| Change the admin | Dashboard plugins: navigation, routes, table columns and slots in `apps/dashboard/src/plugins.ts` |

**Not writing Ruby?** Environment variables, webhooks, the Admin API, the TypeScript SDKs, the MCP server and dashboard plugins need none. Ruby is needed to block or change an operation, add a checkout requirement, calculate tax or delivery rates your own way, or add a model or an API endpoint. See [Customization Overview](https://spreecommerce.org/docs/developer/customization/overview.md).

## Things that go wrong

- **Events and webhooks can arrive more than once.** Failed webhook deliveries are retried, and an endpoint is disabled after 15 failures in a row. Make every handler safe to run twice.
- **Some hooks run inside a database transaction.** Do not call an external service there. In your own workflow, use `external_step` for network calls.
- **Ruby code needs `spree eject`.** A new project runs the prebuilt image, which does not load files from `server/`. `spree eject` switches the project to building the backend from `server/`, and `spree dev` then rebuilds it with your changes. Ejecting takes a few minutes and copies the current data into a new development database, unless one is left from an earlier eject, which is kept. Ask the person before doing it. `spree generate` offers to eject first; with no terminal to ask in, it stops and prints the command to run with `--yes`.
- **Subscribers must be registered** in `server/config/initializers/spree.rb`. They are not discovered by file location.
- **Decorators and dependency swaps break on upgrades.** Use a hook, an event, a model extension, a custom field or a provider instead.
- **Prices are per currency and stock is per location.** Read both in the context of the customer's market and delivery address.
- **One order can have several fulfillments**, one per stock location and delivery method. A fulfillment can travel as several deliveries, each with its own tracking number.
- **Never put a secret key in client-side code.** Storefronts use the publishable key.

## Spree 6 compared with older versions

Much of what is written about Spree online, and much of what an AI model remembers, describes Spree 4 or 5. Check what you recall against this table. Later Spree 5 releases already shipped parts of the right-hand column, such as the v3 APIs and the CLI.

| | Spree 4 and 5 | Spree 6 |
|---|---|---|
| Architecture | A monolithic, full-stack application | Headless: an API backend, with every interface a client of its APIs |
| Languages | Ruby | TypeScript and Ruby. Dashboard plugins, webhooks, the Admin API and the SDKs need no Ruby |
| Backend | Installed into an application you build and maintain | Runs in Docker, from the official prebuilt image (`ghcr.io/spree/spree`) |
| Admin | Rendered by the backend | A React dashboard you own and extend with plugins |
| Storefront | Rendered by the backend | A Next.js storefront, or any client of the Store API |
| APIs | API v2 | API v3: Store, Admin and Seller REST APIs with OpenAPI specs and typed SDKs |
| Command line | — | The Spree CLI (`@spree/cli`): run, upgrade and extend a project, and call the Admin API |
| Marketplace | Needed the Enterprise Edition | In the open-source core: seller onboarding, split orders, commissions, payouts and a seller panel |
| B2B and wholesale | — | In the open-source core: companies, price lists, catalogs, quantity rules and tax exemptions |
| Cross-border and omnichannel | — | Markets, channels, automatic tax, customs duties and fees |
| Operations | — | Purchase orders, stock reservations, live carrier rates, shipping labels, returns, exchanges and claims, built-in reporting |
| MCP server | — | Built into every new store: staff run the store from Claude, ChatGPT or another AI assistant |
| AI coding agents | — | Agent skills, the Admin API from the command line (`spree api`), a docs MCP server and docs published for agents |
| Integrations | Mostly custom code inside the application | Webhooks, APIs and provider contracts for warehouses and carriers, seller payouts, tax, search and your identity provider |

The full comparison, with every business feature, is in [Spree 6 compared with Spree 4 and 5](https://spreecommerce.org/docs/developer/upgrades/spree-6-vs-older-versions.md).

Moving an existing project? See the [Spree 6.0 upgrade guide](https://spreecommerce.org/docs/developer/upgrades/5.6-to-6.0.md), the [removed Ruby APIs](https://spreecommerce.org/docs/developer/upgrades/removed-apis.md) and [migrating from Storefront API v2](https://spreecommerce.org/docs/api-reference/store-api/migrating-from-storefront-api-v2.md).

## Where to go next

- [Architecture and core concepts](https://spreecommerce.org/docs/developer/core-concepts/architecture.md)
- [Store API](https://spreecommerce.org/docs/api-reference/store-api/introduction.md), [Admin API](https://spreecommerce.org/docs/api-reference/admin-api/introduction.md) and [Seller API](https://spreecommerce.org/docs/api-reference/seller-api/introduction.md)
- [TypeScript SDK](https://spreecommerce.org/docs/developer/sdk/quickstart.md) and [Spree CLI](https://spreecommerce.org/docs/developer/cli/installation.md)
- [Customization](https://spreecommerce.org/docs/developer/customization/overview.md), [event subscribers](https://spreecommerce.org/docs/developer/customization/subscribers.md), [workflows and hooks](https://spreecommerce.org/docs/developer/customization/workflows.md), [database models](https://spreecommerce.org/docs/developer/customization/models.md), [events](https://spreecommerce.org/docs/developer/core-concepts/events.md) and [webhooks](https://spreecommerce.org/docs/developer/core-concepts/webhooks.md)
- [Dashboard customization](https://spreecommerce.org/docs/developer/dashboard/customization/quickstart.md)
- [Build a marketplace](https://spreecommerce.org/docs/developer/how-to/build-a-marketplace.md) and [build a B2B store](https://spreecommerce.org/docs/developer/how-to/build-a-b2b-store.md)
- [Agentic development](https://spreecommerce.org/docs/developer/agentic/overview.md), [agent skills](https://spreecommerce.org/docs/developer/agentic/agent-skills.md), [docs MCP server](https://spreecommerce.org/docs/developer/agentic/docs-mcp.md) and [docs for agents](https://spreecommerce.org/docs/developer/agentic/llm-docs.md)
- Admin MCP server: [quick start](https://spreecommerce.org/docs/developer/mcp/quick-start.md), [tools](https://spreecommerce.org/docs/developer/mcp/tools.md), [permissions](https://spreecommerce.org/docs/developer/mcp/permissions.md) and [custom tools](https://spreecommerce.org/docs/developer/mcp/custom-tools.md)
- Connect [Claude](https://spreecommerce.org/docs/user/ai-agents/connect-claude.md) or [ChatGPT](https://spreecommerce.org/docs/user/ai-agents/connect-chatgpt.md) to a store
- [Deployment](https://spreecommerce.org/docs/developer/deployment/quickstart.md) and [upgrades](https://spreecommerce.org/docs/developer/upgrades/quickstart.md)
