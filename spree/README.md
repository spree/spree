# Spree

Ruby gems that power the Spree Commerce backend — models, services, workflows, the REST APIs, and transactional emails.

Spree 6 is headless. These gems make an API-only Rails application: there is no Rails storefront and no Rails admin. The admin is a React dashboard (`packages/dashboard`), the storefront is a separate [Next.js application](https://github.com/spree/storefront), and both call the REST APIs these gems serve. Code and tutorials written for Spree 4 and 5 (`spree_frontend`, `spree_backend`, API v2, the checkout state machine) do not apply: see [Spree 6 compared with Spree 4 and 5](https://spreecommerce.org/docs/developer/upgrades/spree-6-vs-older-versions).

## Structure

```
spree/
├── core/               # spree_core — models, services, business logic
├── api/                # spree_api — REST APIs (Store, Admin and Seller API v3)
├── dashboard/          # spree_dashboard — hosts the React admin dashboard (optional)
├── emails/             # spree_emails — transactional emails (optional)
├── mcp/                # spree_mcp — MCP server for the back office
├── opentelemetry/      # spree_opentelemetry — distributed tracing
├── providers/          # payment, tax, shipping and search providers (spree_stripe, spree_adyen, spree_avalara, …)
├── spree.gemspec       # meta-gem (installs core + api)
├── template.rb         # Rails application template for new projects
├── Gemfile             # shared dependencies for development/testing
├── Rakefile            # gem build, test, and release tasks
└── lib/                # shared generators
```

## Installation

Start a new project with `create-spree-app`. You need Node.js, Git and Docker; the backend runs as a prebuilt Docker image, so there is no Ruby to install:

```bash
npx create-spree-app@latest my-store
```

It sets up the backend, the admin dashboard and, optionally, the Next.js storefront, and installs the [Spree CLI](https://spreecommerce.org/docs/developer/cli/installation) that runs them. See the [quickstart](https://spreecommerce.org/docs/developer/getting-started/quickstart).

### Adding Spree to a Rails application

To build the backend from the gems instead, add them to a Rails application's Gemfile:

```ruby
gem 'spree'
gem 'spree_dashboard'  # optional
gem 'spree_emails'     # optional
```

Then install them and run the installer:

```bash
bundle install
bin/rails generate spree:install
```

Or generate a new application from the template:

```bash
rails new my_store -m https://raw.githubusercontent.com/spree/spree/main/spree/template.rb
```

## Running Tests

Each gem has its own test suite. First install the shared dependencies, then set up the specific gem:

```bash
# 1. Install shared dependencies (required once)
cd spree
bundle install

# 2. Set up and run tests for a specific gem (e.g. core)
cd core
bundle install
bundle exec rake test_app   # generates a dummy Rails app for testing
bundle exec rspec
```

Replace `core` with `api`, `emails`, `dashboard` or `mcp` to test other gems.

By default tests run against SQLite3. To use PostgreSQL:

```bash
DB=postgres DB_USERNAME=postgres DB_PASSWORD=password DB_HOST=localhost bundle exec rake test_app
```

Run a single spec:

```bash
cd spree/core
bundle exec rspec spec/models/spree/product_spec.rb
bundle exec rspec spec/models/spree/product_spec.rb:42
```

### Parallel tests

```bash
cd spree/core
bundle exec rake parallel_setup
bundle exec parallel_rspec spec
```

## Building & Releasing Gems

```bash
cd spree
bundle exec rake gem:build     # build all gems
bundle exec rake gem:release   # push to RubyGems
```

## Generating TypeScript Types

Types for the SDK are generated from API serializers:

```bash
cd spree/api
bundle exec rake typelizer:generate
```

## Generating OpenAPI Spec

The OpenAPI specifications are generated from rswag integration tests:

```bash
cd spree/api
bundle exec rake rswag:specs:swaggerize
```

Output: `docs/api-reference/store.yaml`, `admin.yaml` and `seller.yaml`. The task sorts them with a Node script, so run `pnpm install` in the repository root first.

`pnpm generate`, run from the repository root, regenerates everything in order: the TypeScript types, the OpenAPI specs and the SDK files built from them.
