# Spree Commerce threat model

Read by Anthropic's OSS Scanner before it studies this repository. It says what Spree is, who attacks it, where their input enters, and how we rate what they can do.

## What Spree is

An open-source, headless e-commerce platform. A store is a Ruby on Rails application (ours is [spree-starter](https://github.com/spree/spree-starter)) that loads the gems in `spree/`. Everything a shopper, a merchant or a seller does goes through a JSON API. There are no server-rendered pages.

| Path | What it is |
| --- | --- |
| `spree/core` | `spree_core`: models, workflows (cart, checkout, payments, fulfilment, returns, pricing, promotions, inventory), events, webhooks, imports and exports, agent tools |
| `spree/api` | `spree_api`: the Store, Admin and Seller REST APIs under `/api/v3`, inbound provider webhooks under `/api/v3/webhooks`, and the OAuth authorization server under `/oauth` |
| `spree/mcp` | `spree_mcp`: a Model Context Protocol server for the back office, under the Admin API's permission rules |
| `spree/emails` | `spree_emails`: transactional emails from Liquid and MJML templates that staff can edit |
| `spree/dashboard` | `spree_dashboard`: serves the built admin dashboard and seller panel from the Rails node |
| `spree/providers/*` | Payment (`spree_stripe`, `spree_adyen`, `spree_paypal_checkout`), tax (`spree_avalara`), shipping (`spree_easypost`) and search (`spree_meilisearch`) integrations |
| `spree/opentelemetry` | Tracing |
| `packages/dashboard*`, `packages/seller-dashboard*` | React single-page apps for staff and for marketplace sellers |
| `packages/sdk`, `admin-sdk`, `seller-sdk`, `sdk-core`, `core` | TypeScript API clients |
| `packages/cli`, `packages/create-spree-app` | Command-line tools that developers run on their own machines |
| `docker/base` | The base image and entrypoint that production images build on |

The storefront is a separate application ([spree/storefront](https://github.com/spree/storefront)) and is not in this repository.

## Who the attacker is

In rising order of what they hold:

1. **Anyone on the internet.** A shopper reaches the Store API through a storefront, which sends a publishable key (`pk_…`, header `X-Spree-API-Key`). The key selects the store and grants nothing else. It comes in two kinds:
   - A **server-side key** (`server_side: true`, the default for new keys) stays on the storefront's servers, which call the Store API for the shopper. Only this kind may name the shopper's address in `X-Spree-Buyer-IP`.
   - A **browser key** (`server_side: false`) ships inside a web or mobile app, so anyone can read it and call the Store API directly.

   Neither kind is an access control. Every Store API endpoint must be safe against a caller who holds either one. What differs is rate limiting:
   - A browser key is limited per key and client address.
   - A server-side key that names a shopper is limited per key and the address it names, so its holder chooses the address. Only the actions that declare `rate_limit_per_server_key` also cap the key across every address, such as sign-in, registration, password reset, and applying a discount code or gift card. A declaration with an `only:` list caps the listed actions. A declaration without one caps every action of its controller: password reset has none, so requesting a reset and completing it are both capped. No other action is capped: removing a discount code is not, and neither are product reads.
   - A server-side key that names no shopper shares one bucket per key.

   `X-Spree-Buyer-IP` taking effect on a browser key, or outside the Store API, is a vulnerability.
2. **A guest shopper** with their own cart token (`X-Spree-Token`).
3. **A signed-in customer**, holding a customer JWT (audience `store_api`). Includes a member of a B2B company whose company role is limited.
4. **A marketplace seller**, holding a seller JWT (audience `seller_api`). A seller must never reach another seller's data or the marketplace operator's.
5. **Staff with a limited role**, holding an admin JWT (audience `admin_api`, authorized by CanCanCan), and **an integration with a secret key (`sk_…`) limited by scopes**. Either one doing something its role or scopes do not allow is a vulnerability.
6. **A connected app or MCP client** holding an OAuth token with limited scopes.
7. **An unauthenticated sender to the webhook endpoints**, pretending to be a payment, payout or fulfilment provider.
8. **A third party whose data Spree fetches or parses**: a CSV file a staff member imports, a URL Spree is told to fetch, a carrier or gateway response.

Several stores can share one installation. Store-owned data belongs to exactly one store, and a credential of one store reaching another store's data is a vulnerability at every level above.

Assess against spree-starter on `main` with its production defaults. Say so when a finding depends on a non-default setting, a decorator, or a swapped `Spree::Dependencies` class.

## Where untrusted input enters

- **Store API** (`spree/api/app/controllers/spree/api/v3/store`): catalog reads, carts and checkout, payment sessions, registration, login, password reset, customer account, addresses, saved payment methods, wishlists, B2B companies and invitations, newsletter sign-up, personal-data requests and their download links, digital download links, data feeds.
- **Admin API** (`…/v3/admin`) and **Seller API** (`…/v3/seller`): every write, every Ransack filter (`q[...]`), every `expand` and `fields` parameter, bulk operations, file uploads, imports.
- **Request headers** that change behaviour: `X-Spree-API-Key`, `Authorization`, `X-Spree-Token`, `X-Spree-Channel`, `X-Spree-Seller-Id`, `X-Spree-Buyer-IP`, `X-Spree-Locale`, `X-Spree-Currency`, `Idempotency-Key`, `Host`, `Origin`.
- **Tokens a client holds**: JWTs, refresh tokens, guest cart tokens, password-reset and invitation tokens, signed file ids, digital-link tokens, OAuth codes and tokens, API keys.
- **Inbound webhooks** (`…/v3/webhooks`): payment, payout and fulfilment events, authenticated only by the provider's signature.
- **OAuth** (`/oauth/authorize`, `/oauth/token`, `/oauth/revoke`, dynamic client registration and consent): redirect URIs, PKCE, scopes.
- **MCP server** (`spree/mcp`) and agent tools (`spree/core/app/tools`): tool arguments, and the permission each tool checks.
- **Files**: uploads (`POST /files`, Active Storage), product media, invoices and order documents, CSV imports, and anything parsed or resized after upload.
- **URLs Spree fetches**: outbound webhook endpoints, media and import sources, provider callbacks.
- **Stored text that is shown to someone else later**: a customer's name, address, order note or company name shown in the admin dashboard, in emails, in exports and in generated invoices; product and page content shown in the storefront.
- **Staff-edited templates**: Liquid and MJML email templates.

## Trusted (out of scope)

- The store developer's own code and configuration: decorators, extensions, initializers, `Spree::Dependencies` swaps, environment variables, `SECRET_KEY_BASE` and the Active Record encryption keys.
- The database, the cache, the job queue and the file storage service, and anything read back from them that a remote user could not have written.
- A staff member with every permission (the store owner) acting inside the store they own. What such a person can do to the server itself is in scope: code execution, reading another store's data, reading files or internal network services.
- The Rails console, rake tasks, generators, migrations and upgrade tasks, and their arguments.
- Development and test surfaces: `spec/`, `spree/core/lib/spree/testing_support`, the generated `spec/dummy` apps, sample and seed data and its passwords, `Spree::StoreScopeGuard` (a development tripwire, not a production control), anything reachable only when `Rails.env` is development or test. Do report one of these if it is reachable in production by default.
- `docs/`, `scripts/`, `.github/`, `.claude/`, `.agents/` and `packages/docs`.
- Third-party gems and npm packages. Report a fault in how Spree calls one. Report a fault inside one to that project. Known advisories in dependencies are handled by Dependabot and the weekly audit, so leave them out.
- `/src/server` is a copy of spree-starter and belongs to another repository. A finding in its configuration is welcome, and should say that it belongs to spree-starter.

## Components that matter most

1. **Who may see or change what.** Store API ownership checks (`Spree::Storefront::AccessPolicy`, guest cart tokens), Admin API permissions (CanCanCan abilities, secret-key scopes in `ScopedAuthorization`), seller isolation, B2B company roles, and the store scope on every lookup, including incidental ones such as a `stock_location_id` taken from the request body.
2. **Sign-in and credentials.** JWT issue and decode with its audiences, refresh tokens, password reset, invitations, API key lookup, OAuth, rate limits on these endpoints and the `X-Spree-Buyer-IP` header.
3. **Money.** Prices a buyer cannot set, totals, promotions and coupon codes, gift cards and store credit, payment sessions, capture and refund amounts, returns and credit notes, idempotency and races between concurrent requests. A flaw in business logic that lets a buyer pay less than they owe, or get back more than they paid, is a security finding.
4. **Provider webhooks and payment gems.** Signature checks, replayed events, and events that name another store's or another order's payment.
5. **What the API returns.** Store serializers must never expose cost prices, internal statuses, metadata, timestamps or back-office relations. Ransack allow-lists on models decide what any caller can filter by, so a filter on a secret column or across stores is a leak.
6. **Files.** Ownership of uploads, signed ids, private files such as invoices, shipping labels and personal-data exports, digital downloads, content types and path handling.
7. **Server-side requests and parsing.** Outbound webhooks, URL fetches, CSV imports, image processing.
8. **Templates and output.** Liquid and MJML rendering, HTML in emails and invoices, CSV exports opened in a spreadsheet, and anything the dashboards render from stored data.
9. **MCP server and agent tools**, which must enforce the same permissions as the Admin API endpoint they stand for.
10. **The dashboards and SDKs**: cross-site scripting, token storage and refresh, open redirects. And the **CLI**: commands built from user input, and files it downloads and runs.

Least important: `spree/opentelemetry`, `packages/dashboard-plugin-example`, `packages/dashboard-sentry`.

## What has gone wrong before

These are the published advisories about the APIs, from https://github.com/spree/spree/security/advisories. Advisories about the server-rendered Rails storefront, which Spree 6 no longer has, are left out. Some of the ones below name API v2, which is also gone. The mistakes behind them are not gone with that code, so look for each of them in the current Store, Admin and Seller APIs and in the MCP tools.

| Advisory | What happened |
| --- | --- |
| GHSA-4825-p4xm-pcf2 (2026) | `PATCH /store/carts/:id/associate` took over any guest cart by id. It did its own lookup and skipped the cart-token check every sibling action makes. |
| GHSA-xf4v-w5x5-pv79 (2026) | A customer's name or address starting with `=` ran as a formula when staff opened the customer export. |
| GHSA-87fh-rc96-6fr6 (2026) | A guest attached any guest's address to their order through `bill_address_id`. Ownership was checked only for the nested `bill_address_attributes[id]` shape. |
| GHSA-g268-72p7-9j6j (2026) | A customer attached another customer's address to their order through `bill_address_attributes[id]`. |
| GHSA-m2jr-hmc3-qmpr (2020) | An empty string as the order token returned any completed order. |
| GHSA-f8cm-364f-q9qh (2020) | An expired access token still authenticated API requests. |

Three of the six let one shopper reach another's cart or address through a missing ownership check, and two more accepted a blank or expired token. The patterns, and what to check for each:

1. **A record with no owner was treated as anyone's.** Guest carts, orders and addresses have no user. Past code compared `address.user_id == order.user_id` when both were nil, and scoped with `where(user: [nil, current_user])`. For every ownership comparison, scope and ability rule, ask what happens when the owner is nil on either side. A guest's record must be reachable only with its token. Ask the same of every other owner column: seller, company and store.
2. **One action did its own lookup.** Shared finders and policies (`CartResolvable`, `Spree::Storefront::AccessPolicy`, `scoped_resource`, the resource controllers' `scope`) carry the checks. Look at every action that reaches a record another way: custom member actions, nested controllers, `only:` and `except:` lists on authentication callbacks, `skip_before_action`, and anything that overrides `scope` without calling `super`.
3. **The same association was reachable through a second parameter shape.** One advisory was fixed for nested attributes, and the plain `_id` parameter stayed open for another month. Every id in a request body must be resolved through the caller's own scope: `*_id`, `*_ids`, an `id` inside nested attributes, items in an array, bulk operations. When you find one flaw, look for its siblings before you report: the other parameter shape, the same endpoint in the Admin and Seller APIs, the bulk endpoint, and the MCP tool.
4. **An identifier was treated as a secret.** Prefixed ids (`cart_…`, `or_…`) are a reversible encoding of the sequential primary key, and order numbers are short. Knowing one must never be enough. Only tokens are secrets: check how each is generated, compared and expired.
5. **A blank or stale credential was accepted.** Try every token and key lookup with an empty string, a missing header, and a JSON array, object or number in place of a string. Try expired, revoked and rotated tokens, a token of another audience or store, a revoked API key, and a deleted or deactivated account.
6. **Text a shopper wrote reached a staff tool unescaped.** CSV rows now pass through `Spree::CSV::FormulaSanitizer` in `Spree::Export`. Look for a writer that does not use it (a new export, a report, a data feed, a personal-data export), and for the same text in other places staff open: emails, invoices and the dashboard.

## How to exercise it

PostgreSQL does not start by itself. Run `spree-services-start` first. It is safe to run again.

**Specs.** Each gem has its own bundle and its own test app in `spec/dummy`. Run specs from the gem's directory:

```bash
cd /src/spree/api && bundle exec rspec spec/controllers/spree/api/v3/store/carts_controller_spec.rb
cd /src/spree/core && bundle exec rspec spec/models/spree/order_spec.rb
cd /src/spree/providers/stripe && bundle exec rspec
```

Request and controller specs under `spree/api/spec` drive the full Rails stack and are the best place for a reproduction. Factories are in `spree/core/lib/spree/testing_support/factories`. After changing a migration, rebuild the test app with `cd /src/spree && spree-build-test-app api`. A few provider specs call the provider's live API and fail without a network. That is expected.

**A running store.** `/src/server` is spree-starter on this checkout's gems, with a seeded development database (products, customers, orders, a marketplace seller). The image build skips it when spree-starter does not build against this checkout. If `/src/server` is missing, it cannot be made without a network: reproduce with request specs instead.

```bash
cd /src/server && bin/rails server -d -b 127.0.0.1 -p 3000
publishable_key=$(bin/rails runner 'print Spree::Store.default.api_keys.publishable.first.token' | tail -1)
curl -s localhost:3000/api/v3/store/products -H "X-Spree-API-Key: $publishable_key"
curl -s -X POST localhost:3000/api/v3/admin/auth/login -H 'Content-Type: application/json' \
  -d '{"email":"spree@example.com","password":"spree123"}'
curl -s -X POST localhost:3000/api/v3/seller/auth/login -H 'Content-Type: application/json' \
  -d '{"email":"seller@example.com","password":"spree123"}'
```

Both sign-in calls return a JWT to send as `Authorization: Bearer …`. The seeded publishable keys are server-side. Make a browser key with `bin/rails runner 'puts Spree::Store.default.api_keys.create!(name: "Browser", key_type: "publishable", server_side: false).token'`. Every endpoint is described in `docs/api-reference/store.yaml`, `admin.yaml` and `seller.yaml`. Code under `app/` reloads on each request. A change under a gem's `lib/` needs a server restart.

**TypeScript.** Node modules are installed and the packages are built. Run a package's tests with `pnpm --filter @spree/sdk test` from `/src`. Packages import each other's built `dist`, so if a `packages/*/dist` directory is missing, run `pnpm build` from `/src` first. It needs no network. No browser is installed.

## How we rate severity

- **Critical**
  - Code execution on the server, SQL injection, or reading arbitrary files, without staff credentials.
  - Becoming staff, or forging any JWT, API key or signed token, without the secret.
  - Reading or changing the orders, personal data or payment data of customers in bulk without being staff of that store.
- **High**
  - A customer, guest or seller reading or changing another customer's or seller's data (orders, addresses, carts, saved payment methods, payouts).
  - A credential of one store reaching another store's data.
  - A limited staff role, scoped secret key or OAuth token doing what its permissions do not allow.
  - Taking over an account, for example through password reset, invitations or token handling.
  - Getting goods or money without paying: an order completed unpaid, a price or total the buyer controls, unlimited reuse of a gift card, store credit, coupon or refund.
  - A forged or replayed provider webhook that marks a payment paid, refunded or paid out.
  - Stored cross-site scripting in the dashboard or seller panel planted by a shopper, customer or seller.
  - Server-side request forgery that an anonymous user, customer or seller can trigger and read the response of.
  - Code execution, arbitrary file read, or access to another store, by any staff member.
- **Medium**
  - The Store API exposing a field it must not (cost price, metadata, internal status), or a hidden catalog, product or price.
  - A bounded business-logic gain: one promotion applied outside its rules, a stock or quantity rule bypassed.
  - Blind server-side request forgery, or one only staff can trigger.
  - Denial of service from one small request or a handful of them.
  - Bypassing a rate limit on sign-in, password reset or another guessable secret.
  - Spreadsheet formula injection in an export, HTML injection in an email, open redirect, cross-site scripting between staff members.
- **Low**
  - Anything that needs a non-default configuration or a store owner's cooperation.
  - Hardening gaps with no direct path to harm: a missing header, a verbose error, finding out whether an email address has an account.

Rate by what the attacker can do in a default installation, not by the class of bug. Name the least-privileged credential that works.

## Already known, do not report

- Anything that needs `SECRET_KEY_BASE`, the encryption keys, database access or console access to begin with.
- The sample-data passwords, and default credentials that exist only in development.
- Webhook signing secrets, gateway customer ids and OAuth tokens being stored in plain text when the Active Record encryption keys are not set. This is documented.
- A browser publishable key being readable by anyone.
- The holder of a server-side publishable key choosing the address its requests are counted under. This is documented, and `rate_limit_per_server_key` exists for it. Do report an endpoint that checks a guessable secret and does not declare that cap.
- Denial of service that needs a sustained flood or very large requests.
- Deprecated code paths that only log a deprecation warning, unless the deprecated path skips a check that the current path makes.
