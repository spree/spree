# Spree API

[![Gem Version](https://badge.fury.io/rb/spree_api.svg)](https://badge.fury.io/rb/spree_api)

Spree API serves the REST APIs that storefronts, mobile apps, the admin dashboard and integrations use to talk to Spree Commerce.

Spree 6 serves API v3 only. API v2 (`/api/v2/storefront` and `/api/v2/platform`) is removed: see [Migrating from the Storefront API v2](https://spreecommerce.org/docs/api-reference/store-api/migrating-from-storefront-api-v2).

## Overview

This gem includes:

- **Store API v3** (`/api/v3/store`) - Customer-facing endpoints for products, carts, checkout and customer accounts
- **Admin API v3** (`/api/v3/admin`) - Back-office endpoints for orders, products and store setup
- **Seller API v3** (`/api/v3/seller`) - Endpoints for marketplace sellers
- **Webhooks** - Signed event notifications to external systems
- **API keys** - Publishable keys (`pk_`) for the Store API, and secret keys (`sk_`) with scopes for the Admin API
- **Alba Serializers** - Fast JSON serialization with TypeScript type generation

Each API has an OpenAPI specification ([`store.yaml`](https://spreecommerce.org/docs/api-reference/store.yaml), [`admin.yaml`](https://spreecommerce.org/docs/api-reference/admin.yaml), [`seller.yaml`](https://spreecommerce.org/docs/api-reference/seller.yaml)) and a TypeScript SDK (`@spree/sdk`, `@spree/admin-sdk`, `@spree/seller-sdk`).

## Installation

This gem is included in every Spree installation. No additional steps are required.

## API v3 Endpoints

The full list is in the [API reference](https://spreecommerce.org/docs/api-reference) and the OpenAPI specifications. In a project, `spree api endpoints` lists the Admin API endpoints.

### Store API

The Store API is designed for building storefronts and apps:

```
GET    /api/v3/store/products
GET    /api/v3/store/categories
POST   /api/v3/store/carts
POST   /api/v3/store/carts/:cart_id/items
POST   /api/v3/store/carts/:id/complete
POST   /api/v3/store/auth/login
GET    /api/v3/store/customers/me
```

A cart holds checkout. Completing it creates the order; there is no checkout state machine. When a marketplace cart holds items from several sellers, completion returns an order group with one order per seller instead of a single order.

### Admin API

The Admin API manages the store:

```
GET    /api/v3/admin/orders
POST   /api/v3/admin/products
PATCH  /api/v3/admin/products/:id
```

Records are identified by prefixed IDs such as `prod_86Rf07xd4z`, never by database IDs.

## Authentication

### API keys

Create keys in the dashboard under **Settings → API Keys**, or with `spree api-key create` in a project. Pass a key in the `X-Spree-Api-Key` header:

```bash
# Store API: a publishable key, safe to use in a browser
curl -H "X-Spree-Api-Key: pk_xxx" \
  https://your-store.com/api/v3/store/products

# Admin API: a secret key, limited to the scopes it was given. Server-side only
curl -H "X-Spree-Api-Key: sk_xxx" \
  https://your-store.com/api/v3/admin/orders
```

A signed-in customer or admin also sends a JWT in `Authorization: Bearer <token>`.

### Guest Cart Token

A guest's cart is identified by the token returned when the cart is created. Send it in the `X-Spree-Token` header:

```bash
curl -H "X-Spree-Api-Key: pk_xxx" \
  -H "X-Spree-Token: CART_TOKEN" \
  https://your-store.com/api/v3/store/carts/cart_xxx
```

## Serializers

API v3 uses Alba serializers for fast JSON serialization. Serializers are organized by scope:

- `app/serializers/spree/api/v3/` - Store API serializers
- `app/serializers/spree/api/v3/admin/` - Admin API serializers

Customize serializers by creating your own:

```ruby
# app/serializers/my_app/product_serializer.rb
module MyApp
  class ProductSerializer < Spree::Api::V3::ProductSerializer
    attribute :custom_field
  end
end

# Configure in initializer
Spree.api.product_serializer = 'MyApp::ProductSerializer'
```

## TypeScript Types

TypeScript types are automatically generated from serializers using [typelizer](https://github.com/skryukov/typelizer):

```bash
# Generate TypeScript types
bundle exec rake typelizer:generate
```

Types are written to `packages/sdk/src/types/generated/`, `packages/admin-sdk/src/types/generated/` and `packages/seller-sdk/src/types/generated/`. Each SDK exports them under the resource's name, for example `Product` and `Order`.

## Testing

```bash
cd api
bundle exec rake test_app  # First time only
bundle exec rspec
```

## Documentation

- [API Reference](https://spreecommerce.org/docs/api-reference)
- [Store API authentication](https://spreecommerce.org/docs/api-reference/store-api/authentication)
- [Admin API authentication](https://spreecommerce.org/docs/api-reference/admin-api/authentication)
