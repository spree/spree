# frozen_string_literal: true

require 'spec_helper'
require 'rswag/specs'

# Load OpenAPI helpers
require 'spree/api/openapi/schema_helper'
require 'spree/api/openapi/filter_documentation'
require 'spree/api/testing_support/openapi'

# Local development first, then the installation's own domain.
openapi_servers = [
  { url: 'http://{defaultHost}', variables: { defaultHost: { default: 'localhost:3000' } } },
  {
    url: 'https://{store_domain}',
    variables: {
      store_domain: { default: 'store.example.com', description: 'The domain your Spree API is served from' }
    }
  }
]

RSpec.configure do |config|
  # Output to the main spree docs directory at /docs/api-reference/
  config.openapi_root = Rails.root.join('../../../../docs').to_s

  config.openapi_specs = {
    # Store API v3 - Customer-facing storefront API
    'api-reference/store.yaml' => {
      openapi: '3.0.3',
      info: {
        title: 'Store API',
        contact: {
          name: 'Spree Commerce',
          url: 'https://spreecommerce.org',
          email: 'hello@spreecommerce.org',
        },
        description: <<~DESC,
          Spree Store API v3 - Customer-facing storefront API for building headless commerce experiences.

          This file describes version 3 of the Store API, as served by Spree 6.

          ## Authentication

          The Store API uses three authentication methods:

          ### API Key (Required)
          All requests must include a publishable API key in the `x-spree-api-key` header.

          ### JWT Bearer Token (For authenticated customers)
          After login, include the JWT token in the `Authorization: Bearer <token>` header.

          ### Guest cart token (For guest checkout)
          Creating a cart as a guest returns a `token`. Send it in the `X-Spree-Token` header to
          read and change that cart, to complete its checkout and then to read the order it
          placed. After the guest signs in, associate the cart with their account
          (`PATCH /api/v3/store/carts/{id}/associate`).

          ## Response Format

          All responses are JSON, except file downloads such as product feeds, whose errors are still JSON. List endpoints return paginated responses with `data` and `meta` keys.

          ## Error Handling

          Errors return a consistent format:
          ```json
          {
            "error": {
              "code": "record_not_found",
              "message": "Product not found"
            }
          }
          ```
        DESC
        version: 'v3'
      },
      paths: {},
      servers: openapi_servers,
      externalDocs: { description: 'Guides and concepts', url: 'https://spreecommerce.org/docs/api-reference/store-api/introduction' },
      tags: [
        { name: 'Authentication', description: 'Customer authentication (login, logout, token refresh)' },
        { name: 'Product Catalog', description: 'Products and categories' },
        { name: 'Carts', description: 'Shopping cart management' },
        { name: 'Orders', description: 'Order lookup' },
        { name: 'Customers', description: 'Customer account, addresses, saved payment methods, and order history' },
        { name: 'Markets', description: 'Markets, countries, currencies, and locales' },
        { name: 'Store', description: "The current store's name and default SEO metadata" },
        { name: 'Wishlists', description: 'Customer wishlists' },
        { name: 'Newsletter Subscribers', description: 'Guest and customer newsletter subscriptions (double opt-in)' },
        { name: 'Policies', description: 'Store policies (return policy, privacy policy, terms of service)' },
        { name: 'Digital Links', description: 'Digital product downloads' },
        { name: 'Product Feeds', description: "The store's product feeds, which the storefront reads with a server-side key" }
      ],
      components: {
        securitySchemes: {
          api_key: {
            type: :apiKey,
            name: 'x-spree-api-key',
            in: :header,
            description: 'Publishable API key for store access'
          },
          bearer_auth: {
            type: :http,
            scheme: :bearer,
            bearerFormat: 'JWT',
            description: 'JWT token for authenticated customers, or the OAuth access token of an application a customer connected. ' \
                         'An application reaches only the endpoints its scopes open'
          },
          order_token: {
            type: :apiKey,
            name: 'x-spree-token',
            in: :header,
            description: 'A cart or order token. It proves the caller holds that cart or order.'
          }
        },
        schemas: Spree::Api::OpenAPI::SchemaHelper.all_schemas
      }
    },

    # Admin API v3 - Administrative API for managing store resources
    'api-reference/admin.yaml' => {
      openapi: '3.0.3',
      info: {
        title: 'Admin API',
        contact: {
          name: 'Spree Commerce',
          url: 'https://spreecommerce.org',
          email: 'hello@spreecommerce.org',
        },
        description: <<~DESC,
          Spree Admin API v3 - Administrative API for managing products, orders, and store settings.

          This file describes version 3 of the Admin API, as served by Spree 6.

          ## Authentication

          The Admin API requires a secret API key passed in the `x-spree-api-key` header.
          Secret API keys can be generated in the Spree admin dashboard.

          ## Response Format

          All responses are JSON. List endpoints return paginated responses with `data` and `meta` keys.
          Single resource endpoints return a flat JSON object.

          ## Resource IDs

          Every resource is identified by an opaque string ID (e.g. `prod_86Rf07xd4z`,
          `variant_k5nR8xLq`, `or_UkLWZg9DAJ`). Use these IDs everywhere — URL paths,
          request bodies, and Ransack filters all accept them directly.

          ## Error Handling

          Errors return a consistent format:
          ```json
          {
            "error": {
              "code": "validation_error",
              "message": "Validation failed",
              "details": { "name": ["can't be blank"] }
            }
          }
          ```
        DESC
        version: 'v3'
      },
      paths: {},
      servers: openapi_servers,
      externalDocs: { description: 'Guides and concepts', url: 'https://spreecommerce.org/docs/api-reference/admin-api/introduction' },
      # Descriptions for the sidebar groups. Order doesn't matter: the
      # rswag:specs:swaggerize task sorts groups alphabetically, Authentication
      # first (scripts/openapi/sort-paths.mts).
      tags: [
        { name: 'Authentication', description: 'Admin user login, logout, token refresh, and current user profile' },
        { name: 'Allowed Origins', description: 'CORS allowlist for storefront and admin client origins' },
        { name: 'API Keys', description: 'Secret and publishable API keys' },
        { name: 'Categories', description: 'Hierarchical product categories — tree management, repositioning, and product assignments' },
        { name: 'Channels', description: 'Sales channels, product publication across channels, and per-channel order routing rules' },
        { name: 'Custom Fields', description: 'Custom field definitions for products, variants, customers, and other resources' },
        { name: 'Customer Groups', description: 'Customer groups for segmenting customers (e.g. wholesale, VIP) used by pricing and promotions' },
        { name: 'Customers', description: 'Customer profiles, addresses, credit cards, and store credits' },
        { name: 'Delivery Settings', description: 'How orders ship — delivery methods and their rules, delivery profiles, and delivery zones' },
        { name: 'Email Templates', description: 'Customer email templates, the email layout and shared partials: drafts, previews, publishing and history' },
        { name: 'Exports', description: 'Async CSV exports of admin resources' },
        { name: 'Files', description: 'Uploading the files that product media, imports, logos and documents use' },
        { name: 'Fulfillments', description: 'Order fulfillments — shipments, fulfill, cancel, resume, split' },
        { name: 'Gift Cards', description: 'Gift cards and gift card batches' },
        { name: 'Imports', description: 'Async CSV imports of admin resources, with per-row status and failed-row retry' },
        { name: 'Maintenance Tasks', description: 'Operator-run data work — backfills, reindexes and upgrade steps — and the record of every run' },
        { name: 'Markets', description: 'Markets — geographic groupings of countries used for pricing, tax, and fulfillment rules' },
        { name: 'Option Types', description: 'Option types and option values used to build product variants (e.g. Size, Color)' },
        { name: 'Orders', description: 'Orders, order items, applied gift cards, and applied store credits' },
        { name: 'Payment Methods', description: 'Configured payment providers and their available types' },
        { name: 'Payments', description: 'Order payments — list, capture, void' },
        { name: 'Pricing', description: 'Prices and price lists for currency-, market-, and customer-group-specific pricing' },
        { name: 'Products', description: 'Products, taxons/categories, product custom field values, and bulk product operations' },
        { name: 'Policies', description: "The store's legal documents — terms of service, privacy, returns, shipping" },
        { name: 'Reasons', description: 'Merchant-owned vocabularies for why a return, claim, refund, cancellation or tax exemption happened' },
        { name: 'Promotions', description: 'Promotions, promotion rules, promotion actions, and coupon codes' },
        { name: 'Refunds', description: 'Order refunds' },
        { name: 'Settings', description: 'Store-level settings — store profile, tags, and configuration' },
        { name: 'Staff', description: 'Admin users, roles, and invitations to the store' },
        { name: 'Stock Locations', description: 'Warehouses and physical fulfillment locations' },
        { name: 'Store Credits', description: 'Prepaid customer balances across all customers, and each balance\'s ledger' },
        { name: 'Variants', description: 'Product variants — the individual SKUs (size/color combinations) sold under a product' },
        { name: 'Webhooks', description: 'Webhook endpoints and webhook delivery history' }
      ],
      components: {
        securitySchemes: {
          api_key: {
            type: :apiKey,
            name: 'x-spree-api-key',
            in: :header,
            description: 'Secret API key for admin access'
          },
          bearer_auth: {
            type: :http,
            scheme: :bearer,
            bearerFormat: 'JWT',
            description: 'JWT token for admin user authentication'
          }
        },
        schemas: Spree::Api::OpenAPI::SchemaHelper.admin_schemas
      }
    },

    # Seller API v3 - The marketplace seller panel
    'api-reference/seller.yaml' => {
      openapi: '3.0.3',
      info: {
        title: 'Seller API',
        contact: {
          name: 'Spree Commerce',
          url: 'https://spreecommerce.org',
          email: 'hello@spreecommerce.org',
        },
        description: <<~DESC,
          Spree Seller API v3 - the marketplace seller panel, where a seller runs
          their own shop inside someone else's marketplace.

          This is a branch of its own, not a narrowing of the Admin API. Every
          endpoint is scoped server-side to the seller the request acts as, which
          is what makes cross-seller access impossible by construction rather
          than by rule. Sellers never call the Admin API.

          This file describes version 3 of the Seller API, as served by Spree 6.

          ## Authentication

          Sign in at `POST /api/v3/seller/auth/login` and send the returned JWT as
          `Authorization: Bearer <token>`. The token carries a `seller_api`
          audience — a token minted for the storefront or the back office is not
          accepted here, and vice versa.

          There is deliberately **no secret API key** for this branch: a
          credential that could act as a seller without a seller signing in is
          exactly what the separate audience exists to prevent.

          ### Choosing a seller

          A user may run more than one seller. Login returns the list; send the
          chosen seller's ID in the `X-Spree-Seller-Id` header on every
          authenticated request. The store is derived from the seller — never
          sent — so no header can widen what a seller reaches. A request that
          names no seller the caller belongs to is rejected with `403`.

          ## Response Format

          All responses are JSON. List endpoints return paginated responses with
          `data` and `meta` keys.

          ## Error Handling

          Errors return a consistent format:
          ```json
          {
            "error": {
              "code": "validation_error",
              "message": "Validation failed",
              "details": { "name": ["can't be blank"] }
            }
          }
          ```
        DESC
        version: 'v3'
      },
      paths: {},
      servers: openapi_servers,
      externalDocs: { description: 'Guides and concepts', url: 'https://spreecommerce.org/docs/api-reference/seller-api/introduction' },
      # See the Admin API's note above.
      tags: [
        { name: 'Authentication', description: 'Seller sign-in, token refresh, logout, and invitation acceptance' },
        { name: 'Account', description: 'The signed-in user, the sellers they may act for, and what they may do' },
        { name: 'Countries', description: 'Country and state reference data for the panel\'s address forms' },
        { name: 'Delivery Methods', description: "The seller's own ways to ship, and the marketplace methods shared with them" },
        { name: 'Delivery Profiles', description: "The marketplace's delivery vocabulary — what kind of goods a product is, which decides how it ships" },
        { name: 'Delivery Zones', description: "The marketplace's destinations, for narrowing where a seller's own method ships" },
        { name: 'Onboarding', description: 'The marketplace checklist a seller completes before admission, and what they submit against it' },
        { name: 'Option Types', description: "The marketplace's option types and values, which a seller builds variants from" },
        { name: 'Policies', description: "The seller's own legal documents, as the marketplace asks them to publish" },
        { name: 'Product Types', description: 'The types a seller may list a product against, and what each adds' },
        { name: 'Products', description: "The seller's own catalog" },
        { name: 'Profile', description: "The seller's own record — presentation, contact details, addresses, and tax registration" },
        { name: 'Stock Locations', description: 'Where the seller keeps stock, and so where their returns are sent' },
        { name: 'Team', description: 'Who runs this seller, and the invitations nobody has accepted yet' },
        { name: 'Files', description: 'Uploading the files a profile, a submission or an import uses' }
      ],
      components: {
        securitySchemes: {
          bearer_auth: {
            type: :http,
            scheme: :bearer,
            bearerFormat: 'JWT',
            description: 'JWT token for an authenticated seller session (`seller_api` audience)'
          }
        },
        schemas: Spree::Api::OpenAPI::SchemaHelper.seller_schemas
      }
    }
  }

  config.openapi_format = :yaml

  # Runs once every operation is collected and before rswag writes the files.
  config.after(:suite) do
    config.openapi_specs.each_value { |document| Spree::Api::OpenAPI::OperationIds.fill!(document) }
  end

  config.extend Spree::Api::TestingSupport::AdminOperation, type: :request
  config.extend Spree::Api::TestingSupport::ResponseSchema, type: :request
  config.extend Spree::Api::TestingSupport::AgentTools, type: :request
  config.extend Spree::Api::TestingSupport::SdkMethod, type: :request

  # Auto-generate examples from actual test responses
  # This captures real response data and embeds it in the OpenAPI spec
  # Note: We need to modify the example_group's metadata, not the example's,
  # because rswag reads from example_group.metadata in example_group_finished
  config.after(:each, type: :request) do |example|
    # Only process request specs with response metadata (rswag integration tests)
    response_metadata = example.metadata[:response]
    next unless response_metadata
    next unless respond_to?(:response) && response.present? && response.body.present?

    begin
      # Parsed before the entry is created: a file download would otherwise
      # leave an empty JSON media type on a response that never returns JSON.
      example_body = JSON.parse(response.body, symbolize_names: true)
      content = response_metadata[:content] ||= {}
      content['application/json'] ||= {}
      content['application/json'][:example] = example_body
    rescue JSON::ParserError
      # Skip if response body is not valid JSON
    end
  end
end

# Helper module for use in specs
module SwaggerSchemaHelpers
  extend Spree::Api::OpenAPI::SchemaHelper
end
