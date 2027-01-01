# Spree gems — Ruby rules

Rails 8.1 engines, everything namespaced under `Spree::`. Follow Rails conventions and the Rails Security Guide; below is only what Spree does differently.

## Style

- New and changed Ruby lines pass RuboCop with rubocop-rails (`spree/.rubocop.yml`): single quotes, trailing dots on multi-line chains, nested `module` blocks, lines up to 150 characters. Hooks report offenses on the lines you wrote after each edit and block a commit or push until they are fixed. Check by hand with `scripts/lint/rubocop [--fix] [files]`.
- Leave existing code alone: don't reformat lines you didn't need to change. Never add `rubocop:disable` comments to get past the check.

## Architecture

- Logic lives in models, concerns and workflows — not controllers or serializers. Add a service only when a model or concern won't do.
- Per-request context: `Spree::Current.store`, `.currency`, `.locale`.
- Customers and staff: `Spree.customer_class` and `Spree.admin_user_class`, never a user model constant (`Spree.user_class` is deprecated).
- Customers belong to a store: look one up and build one through `store.customers`. A lookup by email or id without a store is a bug (`docs/plans/6.2-store-owned-customers.md`).
- Swappable classes are registered in `Spree::Dependencies` (`Spree::Dependencies.cart_add_item_workflow = 'MyApp::AddItem'`). The old `*_service` keys are deprecated, and some are no longer consulted at all.
- What ships for a line item is the fulfilment item's own variant, never `line_item.variant`: a kit line will ship its components (`docs/plans/6.3-kits.md`).
- Removing a public Ruby API (a class, a method or a scope, once its deprecation shim is gone) adds it to `Spree::RemovedApis::REMOVED` in `core/lib/spree/removed_apis.rb`, under the release that removed it, with what replaced it. The `NoMethodError` or `NameError` then names the replacement, so coding agents and upgraders working from old Spree knowledge are pointed to the current API. Then regenerate the docs page that lists them: `UPDATE_DOCS=1 pnpm test:rspec core spec/lib/spree/removed_apis_spec.rb`.
- YARD comments (`@param`, `@return`) on classes and non-obvious public methods only; never on private helpers.
- Descriptive variable names, no abbreviations.
- Jobs that iterate over records use `ActiveJob::Continuable`.
- Every job namespace has its own queue: jobs in `Spree::DataFeeds` declare `queue_as Spree.queues.data_feeds`. Add the key to `Spree.queues` in `spree/core/lib/spree/core.rb` with `:default` as its value, so an installation that does not list the queue still runs the jobs, and add the queue to the Sidekiq list in `docs/developer/deployment/background_jobs.mdx`.
- Report errors with `Rails.error.report(error, source: 'spree.<area>')`, not `Rails.logger.error`, so they reach the diagnostics error log (`docs/plans/6.0-diagnostics-and-issue-reporting.md`).
- **Imports:** platform-specific column names and values belong in an import preset, never in `Spree::ImportSchemas::*` or a row processor. Row processors read `attributes`, never `row.data_json`. Historical orders brought in from another system go through `Spree::Orders::ImportHistorical`, which moves no stock and sends no notifications. Orders Spree sells itself (admin orders, subscription renewals) keep using `Orders::Create` and `Orders::Complete` (`docs/plans/6.2-csv-import-presets-and-order-import.md`).
- Apply YAGNI and DRY approaches

## Models

```ruby
class Spree::Product < Spree.base_class
  include Spree::SingleStoreResource   # belongs_to :store
  include Spree::HasCustomFields
  include Spree::Metadata

  acts_as_paranoid
  publishes_lifecycle_events

  has_many :variants, class_name: 'Spree::Variant', dependent: :destroy
  validates :slug, presence: true, uniqueness: { scope: spree_base_uniqueness_scope }
end
```

- Inherit from `Spree.base_class`. Store-owned data includes `Spree::SingleStoreResource`; only global reference data (countries, roles) and children of a parent (variants under products) go unscoped.
- Tier-1 models publish events via `publishes_lifecycle_events`.
- Always pass `class_name` and `dependent` on associations; `dependent: :destroy_async` for high-fanout ones.
- String columns, never Rails enums. **No state machines**: declare statuses with `has_status` (column `status`) and move records between them with workflows (`docs/plans/6.0-normalize-state-to-status.md`).
- Value objects use `ActiveModel::Model` + `ActiveModel::Attributes`, never `Struct` (e.g. `Spree::PickupPointOption`).
- Uniqueness validations use `scope: spree_base_uniqueness_scope`, backed by a unique index.
- Use `Model.table_name`, never a hardcoded table name. Bulk writes use `insert_all` / `upsert_all` (MySQL needs special handling).
- Options and configuration are [model preferences](../docs/developer/customization/model-preferences.mdx).
- Workflows and services write behaviour inline as named steps; they don't delegate to model business methods.
- A write that changes what a collection rule reads about a product (its price, stock, tags, categories) calls `product.auto_match_collections(changed: [:prices])`, or `Spree::Product.bulk_auto_match_collections` when it skips callbacks. Rule types declare what they read with `reads`; never name a rule class at the write (`docs/plans/6.1-collections-merchandising.md`).
* Always try to use standard Rails and ActiveRecord methods, validations, scopes, associations before writing custom code
* Delegating methods and associations are always good choice to make the code easy to follow and skip custom methods

## Migrations

- A new model, or a migration, association or value list that changes one, updates its TypeScript model in `@spree/server/db` in the same pull request. The few models without one are in `TypescriptModels::Schema::NOT_COVERED`, each with a reason. A new model with `has_prefix_id` also adds its prefix to `ID_PREFIXES` in `packages/core/src/id-prefixes.ts`. Refresh the facts with `UPDATE_TYPESCRIPT_MODELS=1 pnpm test:rspec core spec/typescript_models/schema_spec.rb`, then change `packages/server/src` until `pnpm --filter @spree/server test` passes (`docs/plans/6.2-typescript-models.md`).
- New migrations target `ActiveRecord::Migration[8.1]`; existing ones keep `[7.2]`. **Never edit a migration that has shipped.**
- `null: false` on required columns, from the migration that adds them. A column that something empties on purpose (`dependent: :nullify`, `update_all(column: nil)`) stays nullable.
- **A new table has a foreign key constraint on every reference it can**, with its `on_delete` chosen: `t.references :product, null: false, foreign_key: { to_table: :spree_products, on_delete: :cascade }`. Existing columns stay without one.
  - `:cascade` for a row that means nothing without its parent, `:nullify` for an optional link, and no `on_delete`, which refuses the delete, for history such as payments.
  - The database cascades without callbacks or events. Where those matter, `dependent: :destroy` on the parent removes the rows first. `dependent: :destroy_async` runs after the parent is gone, so it cannot be combined with a constraint that refuses the delete.
  - No constraint on a polymorphic reference, or on one to a customer or an admin user: an app can use its own tables for those (`Spree.customer_class`, `Spree.admin_user_class`).
  - A soft delete only updates the row, so no `on_delete` runs.
- Defaults (`docs/plans/6.2-database-constraints.md`). A default is the same in the database, in Ruby and in `@spree/server/db`; `spec/models/spree/database_defaults_spec.rb` and the schema test compare them.
  - A boolean is `null: false` with a default, unless empty has a meaning of its own.
  - A status is `null: false`. It has a default only when its starting value is harmless, such as `draft` or `pending`. Where that value says that something happened, such as the `completed` of a refund, leave the default out, so that a write that forgets it fails.
  - Integer and decimal columns have defaults. Other string columns have none: the creating workflow sets them.
- Must run on PostgreSQL, MySQL and SQLite: guard JSON with `t.respond_to?(:jsonb) ? t.jsonb(...) : t.json(...)`. One `metadata` JSON column per table; `preferences` columns are JSON, secrets are `:password` preferences in an encrypted `secret_preferences` text column (`docs/plans/6.0-json-preferences.md`).
- Data transformations go in rake tasks, never migrations. Soft delete is `paranoia` plus a `deleted_at` column.
- Don't write specs for migrations. Check a migration by running it against the dummy app's database and reading the resulting schema.

## API controllers (`spree/api`)

`Spree::Api::V3::ResourceController` provides Pagy, Ransack, CanCanCan, prefixed-ID lookup and HTTP caching. The `Store::`, `Admin::` and `Seller::` subclasses differ in credentials and defaults: Store is read-only unless a resource opts into writes; Admin is full CRUD by default.

- Credentials: publishable key `pk_` (Store, `X-Spree-API-Key`); secret key `sk_` (Admin, server-to-server, authorized by [scopes](../docs/plans/5.5-admin-api-key-scopes.md)); JWT bearer (customers and admin users — admin JWT is authorized by CanCanCan); guest cart token `X-Spree-Token`.
- **Scope every lookup to the store** — including incidental ones like a `reason_id` or `stock_location_id` from params. `current_store.<association>` turns a foreign id into a 404. `accessible_by` filters by role, not tenant, so it is no substitute.
- Override `model_class`, `serializer_class` (`Spree.api.<name>_serializer`), `scope` (call `super`), `collection_includes`. A resource written through a workflow overrides `create_workflow` / `update_workflow` (and `*_workflow_arguments`) instead of re-implementing the action, so it keeps the base class's record-level authorization.
- RESTful actions only; promote anything else to a nested controller.
- Store API reads of categories and collections go through `Spree::Api::V3::Store::StorefrontVisibility` (`storefront_categories`, `storefront_collections`), never `current_store.categories` or `.collections` directly — it serves only those published on the request's channel, and a category's subtree hides with it. Code outside a controller checks `Spree::Current.storefront_category_ids` (`docs/plans/6.1-collections-merchandising.md`).
- **Request bodies are flat and declared with `request_params`**, which drives permitting, OpenAPI and the SDK request types (`pnpm generate:params`). Never hand-write a request body in an rswag spec or a request type in an SDK. Money is `:decimal`, countries and currencies are `:country` / `:currency`. A shape used by two or more endpoints is a class in `app/request_schemas/`.
- Extensions add writable attributes with `Spree::Product.additional_permitted_attributes += [...]` (always `+=`). Override `resource_permitted_attributes`, never `permitted_attributes`, or extension attributes are dropped. Seller controllers splat `additional_seller_permitted_attributes` instead.
- `normalize_params` decodes anything shaped like a prefixed ID inside nested hashes — don't enable it on controllers that carry opaque provider values (see `Admin::PaymentMethodsController`).
- Store API company endpoints (planned for 6.2) check a permission key through the storefront access policy (`storefront_access_policy.permitted?('write_company_members', on: company)`). Company keys are catalog scopes for the `company` audience, held by `Spree::CompanyRole` rows each company owns and inherited down the tree. Never a role name, never a `Spree::Role` or `RoleUser` row for a customer, and never a second key registry (`docs/plans/6.2-company-member-roles.md`).
- Ransack allowlists are declared on models (`whitelisted_ransackable_attributes` / `_associations` / `_scopes`). Every entry is a filter any caller can run, so an association from a global model to store-owned rows is a cross-store leak.

## Typed values — never a Ruby class name on the wire

The database stores class names; the API boundary converts them to short names (`Spree::CreditCard` → `credit_card`).

- **STI families selected by `type`** (promotion and price rules, payment methods, integrations, calculators, imports…): serialize with `Model.api_type_for(record.type)`; resolve writes with `subclassed_via` / `find_by_api_type`, which reject a class name. Override `self.api_type` to keep the value stable across a rename. Pickers read the family's `…/types` endpoint, never a hardcoded list.
- **Registry-selected strategy classes** (fulfillment, delivery-rate, tax, payout providers…): base class `extend Spree::ApiTyped`; normalize with `Spree::ApiTyped.class_name_for(registry, value)` plus an inclusion validation; serialize with `api_type_attributes`; load with `Spree::ApiTyped.registered_class` — never `constantize` a stored string. Every new family gets a registry.
- **Polymorphic columns**: serialize with `Spree::Base.polymorphic_api_type`, accept with `polymorphic_type_for(value, candidates)`. The base controller translates `type_*` filters.
- Never special-case old class names; upgrade tasks migrate stored data.

## Serializers (Alba)

Admin serializers extend Store serializers; every serializer an Admin one references has its own Admin counterpart.

- **Store** (customer-facing): public data and display values only — no timestamps, `metadata`, cost prices, internal statuses or back-office relations.
- **Admin**: adds `created_at`, `updated_at`, `deleted_at` (when paranoid), `metadata` and back-office fields.
- Associations are their own serializers, never hand-built hashes. Keep serializers lean; logic goes on the model. Never use `typelize_from`.
- An attribute block only reads: a method call, a format or a one-line fallback. Branching, lookups and queries go on the model (`user.status`, `user.invited_by(store)`), where they are tested once and reused outside the API.
- Value lists: **closed** lists use `enum:` + `enum_type_name:` and are added to `Typelizer::OpenEnums::CLOSED_LIST_NAMES`; **open** lists (`has_status`, kinds extensions can add) use `enum_type_name:` alone; registry-driven `type` attributes stay `:string` with a `comment:` listing the built-ins. Both named kinds are generated into `@spree/core`.
- Deprecated fields are marked (`deprecated: 'Use X. Removed in 6.5.'`), not just described.
- After a serializer change run the type pipeline: `cd spree/api && bundle exec rake typelizer:generate`, then `pnpm generate:zod` from the root (the Lefthook pre-commit hook does both), then integration specs and `bundle exec rake rswag:specs:swaggerize`. Restart Rails — Alba caches definitions at boot.
- Value lists, webhook events and preference types take two steps: Ruby exports JSON to `packages/sdk-core/schemas/`, and `scripts/sdk-types/` writes the TypeScript from it. `typelizer:generate` runs both. After changing only the TypeScript side, run `pnpm generate:sdk-types`.

## Events and webhooks

`record.publish_event('order.completed')`; subscribers in `app/subscribers/spree/` subclass `Spree::Subscriber`. Payloads use Store serializers only — never a hand-built hash or an Admin serializer; extras go in `metadata` (`docs/plans/6.0-typed-webhook-events.md`).

A step a merchant should see on an order publishes an event, and the order timeline records it (`docs/plans/6.1-order-timeline.md`). Metadata keys `actor_id` and `actor_type` are reserved for the actor, which every published event copies from `Spree::Current.actor`. A background job acting for a staff member or an API key sets `Spree::Current.actor`, or its timeline entries name no one.

## MCP and agent tools

**Every new back-office workflow or feature also ships in the MCP server** — anything a merchant can do in the admin dashboard or Admin API, an agent can do too. Tools live in `spree_core` (`Spree.admin_agent_tools`, `app/tools/spree/agent_tools/`), not in `spree_mcp`, so the dashboard assistant gets them as well (`docs/plans/6.0-mcp-server.md`).

**Tools for a shopper's agent live only in `packages/mcp`** (`@spree/mcp`), which the storefront mounts at `/mcp`. They carry the Universal Commerce Protocol's names and objects and reach the Store API only through named `@spree/sdk` methods. A Ruby agent tool is always `:admin`; a store tool is TypeScript, and a host app adds its own with `defineStoreTool`. A tool that needs something the Store API lacks gets a Store API change first. A payment provider gem declares what agents can pay with through `agent_payment_handlers`; core names no provider (`docs/plans/6.2-store-mcp-and-ucp.md`).

- Every Admin API action that isn't plain create, update or destroy is a tool on its own, built from its OpenAPI operation (`docs/plans/6.0-agent-tools-from-openapi.md`): name from the resource and action, description from the summary and description, arguments from the path and request body, permission from the controller's `scoped_resource`. So a new back-office action needs an endpoint and an rswag spec, nothing else. Don't add `expose_workflows` calls (deprecated) or `Spree::Dependencies` keys to reach agents.
- Plain CRUD on a new resource goes through the generic `search_resources` / `get_resource` / `create_resource` / `update_resource` / `delete_resource` tools. These reach a resource only through its Admin API controller (`Spree::AgentTools::ResourceMap`), so a back-office resource needs one. A nested resource takes its parent's id as `parent_id`.
- Anything that is not an Admin API operation (reports, imports, files) gets its own `Spree::AgentTool` subclass, registered in `DefaultCatalog::TOOLS`.
- Leaving an action out takes `agent_tool false, reason: '…'` in its rswag spec. Irreversible, platform-wide or wizard-only steps qualify; "not done yet" doesn't. A custom GET is a tool only with `agent_tool true`. `spree/api/spec/lib/spree/api/agent_tools_contract_spec.rb` fails on an admin action with no operation, an opt-out with no reason, or two actions deriving one tool name; give one an `operationId`.
- An operation's summary and description are how an agent learns the feature: say what it does and when to use it. Update `docs/developer/mcp/tools.mdx` with the new tool.
- A new shopper tool is listed in `docs/developer/mcp/store.mdx`.

## Product feeds

See `docs/plans/6.2-product-feeds.md`.

- A feed is built by a background job and kept on the private storage service; a request only streams the stored file, never a blob, redirect or CDN address. Never build a feed in a request.
- Feed products come through `Products::ForContext` for the default channel and one market; a Google file holds one currency and one language. Product links come from the storefront URL setting, never `Spree::Store#storefront_url`.

## Invoices and receipts

See `docs/plans/6.1-invoices-and-receipts.md`.

- Every invoice, receipt and credit note is a `Spree::Invoice`, uploaded or generated — never an `OrderDocument` row or a loose attachment. Anonymization and seller deletion leave invoices untouched.
- Invoices are never edited: corrections are credit notes, and an upload may be deleted only until it is sent.
- An order, payment or other `HasNumber` value is never an invoice number. A generated number comes from `Spree::InvoiceSequence`, drawn inside the transaction that saves the invoice, never from `spree_number_sequences`.
- The store's legal identity is a `Spree::BusinessEntity`, read through `Spree::Invoice.issuer_for(order)`; never add legal name or tax columns to the store. Core generates only for orders a business entity invoices, never in a seller's name.
- A renderer takes a `Spree::Invoices::Document` of plain values, never records, and is replaced through `Spree::Dependencies.invoice_renderer`.

## Emails (Liquid + MJML)

See `docs/plans/6.0-liquid-mjml-emails.md` and `docs/developer/customization/emails.mdx`.

- Templates are `app/views/spree/<mailer>/<action>.liquid` (that path is a public key), MJML with front-matter subject; never ERB.
- Mailers inherit `Spree::BaseMailer`, wrap sends in `with_store_locale`, and pass data through `email_data(record, Spree::Emails::XyzSerializer)` — templates never touch models. Every record a customer email serializes has its own serializer under `spree/emails/app/serializers/spree/emails/`.
- Never serialize a token: build reset, invitation and download URLs in the mailer.
- Whether to send a customer email is `store.sends_customer_email?(template_key)`, never a direct read of `send_consumer_transactional_emails`, because an active integration may take the email over. An email whose link carries a token Spree must later redeem is never taken over.
- Colors and fonts come from `store.branding`.
- A new or changed customer email updates `docs/developer/customization/email-variables.mdx`, `spree/emails/spec/mailers/spree/rendered_emails_spec.rb` and gets a mailer preview. A new customer email is registered in `Spree.editable_email_templates` with a sample builder; staff and seller emails never are.

## Money, time and translations

- A store's locale and currency come from its default market: `store.default_market.default_locale`, `store.default_market.currency`. The store's own `default_locale`, `supported_locales` and `default_currency` attributes are legacy — never read or set them in new code or specs; give a spec's store its locale by updating its default market.
- Money: `BigDecimal` only — no `.to_f`, `Float()` or float literals on amounts. Use `Spree::Money::Rounding`: `to_currency` to round (only when persisting, serializing or calling a gateway), `to_minor_units` / `from_minor_units`, `parse_canonical` for request input (canonical decimal strings, no locale parsing), `format` for output. A third party that needs a JSON number gets `.to_f` once, with a comment.
- A payment whose gateway answered `requested?` waits in `requested` for the provider's webhook (`docs/plans/6.0-adyen-payment-provider.md`). Code that moves money refuses it, settlement leaves it alone, and code that sums money counts it as authorized. Captured and refunded money counts completed capture events and refunds only (an empty, not yet backfilled status counts as completed); balance checks subtract every refund that has not failed.
- New gateway code never assumes a buyer is present in `authorize` or `purchase`. A gateway says it can charge a saved source unattended with `unattended_payments_supported?`; never branch on a gateway's class to find out. One that answers true charges with `initiator: :merchant` and answers a `failure_kind` when a charge fails. No provider gem uses its provider's own subscription or billing product: Spree owns recurring payments (`docs/plans/6.2-subscriptions.md`).
- Stripe Tax is not part of `spree_stripe`. It is a tax provider gem (`docs/plans/6.1-stripe-tax.md`): its own restricted key, calculation only. Do not read a payment method's secret key to price tax, and do not call Stripe's Tax Transactions API from the payment gem.
- Store dates use the store's zone: `Time.find_zone(store.preferred_timezone) || Time.zone`. Never `Time.zone.parse` operator input meant as a fixed instant — use `iso8601`.
- `I18n.t('spree.<key>')` with the full key (`Spree.t` is deprecated). Keys live in the gem's `config/locales/`, and a new or reworded key is translated in **every** language file there in the same pull request, not only `en.yml`; CI checks only that English is complete (`scripts/lint/translations`). Sort them with `cd spree/core && bundle exec i18n-tasks normalize`. Before removing a key `i18n-tasks unused` reports, check it isn't built dynamically.

## Third-party APIs

Use the official gem when one exists, record tests with VCR (filter secrets), and call through timeouts and retries — slow calls go to jobs. Errors reaching the API consumer must name what to fix in the provider's own words (surface the structured error, not the summary), and a catch-all `rescue` must never swallow a deliberate, well-worded refusal.

## Tests

- RSpec with fixtures, no factories. `use_record_fixtures` in the outermost `describe` loads the shared records of `core/lib/spree/testing_support/record_fixtures/` once per file: `spree_products(:shirt)`, `spree_orders(:placed)`. Take products, orders, carts and stores from there and `update!` what the test is about; create cheap or test-specific records with `create!`, or with a helper of `record_helpers.rb` next to it (`create_payment`, `create_address`, `create_stock_location`), which fills in what the test is not about: state every value the test checks. Add a helper only for a record many specs create. `use_record_fixtures :catalog` loads no orders or carts, `without_record_fixtures` empties the tables for a nested group. The factories in `lib/spree/testing_support/factories/` are deprecated and kept for extensions only.
- No tests for standard Rails validations, associations, etc
- Fold new cases into existing `describe` blocks.
- Controller specs (`render_views`) cover edge cases; rswag integration specs cover only the happy path and simple 422s that feed the OpenAPI examples.
- Every API request in specs is checked for N+1 queries by Prosopite. Fix the query at the reported line (`collection_includes`, a loaded association, one grouped query) — never a per-record `count`, never disabling the guard. Every index spec includes `it_behaves_like 'a list without N+1 queries'` with at least two records.
- Never update or save the shared `@default_store`; stub what the code reads or build another store. Registries and hooks a spec changes must be restored afterwards.
- A response block needs no `schema` when the action renders its controller's serializer: `run_test!` documents it as that schema (`index` as the paginated list) and checks the response against it. Declare `schema` only for a response of another shape — in every response block of that status. `spec/lib/spree/api/testing_support/response_schema_spec.rb` fails on a JSON response the reference publishes without one.
- Every operation in core's OpenAPI files gets an `operationId` from its path and controller action (`orders_cancel`, `products_list`) unless its spec declares one. Only a declared one names an agent tool, so never declare the generated id.
- OpenAPI files in `docs/api-reference/` are generated (`pnpm generate:openapi`, or `pnpm generate` for them and every SDK file built from them) and deterministic: the clock is frozen, so a record that must already be active needs a start in the past. Never edit them by hand; a diff means the API changed. Generate them on the default SQLite test app, which the checked-in files come from: PostgreSQL gives the same ids, but orders the keys of JSON columns and a few unordered lists differently.
