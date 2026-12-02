# @spree/admin-sdk — notes for coding agents

`@spree/admin-sdk` is the TypeScript client for the Admin API v3 of Spree Commerce 6: products, orders, customers, inventory and store settings, for back-office integrations and admin tools. Spree 6 is headless and differs greatly from Spree 4 and 5, so older tutorials, the Platform API v2 and names you remember are usually wrong. Check every name against the types in `dist/` before you use it.

## Create a client

```ts
import { createAdminClient } from '@spree/admin-sdk'

// Server to server: a secret API key, sent as X-Spree-Api-Key
const client = createAdminClient({
  baseUrl: 'https://your-store.com', // the Spree server, without /api/v3/admin
  secretKey: process.env.SPREE_SECRET_KEY, // sk_...; never ship it to a browser
})

// A browser admin tool signs an admin in instead: pass `jwtToken`, or call
// `client.auth.login(...)` and then `client.setToken(token)`.
```

Other options: `storeId`, `retry`, `fetch`, `credentials`, `onRequestComplete`. Per-request options are the last argument of most methods (`idempotencyKey`, `headers`, …).

A secret key carries the scopes it was granted. A call outside them fails with `code: 'access_denied'`, and `error.details.required_scope` names the missing scope (for a signed-in admin, `required_permission`).

## If you remember this → use this

| If you remember this | Use this |
| --- | --- |
| Platform API v2 (`/api/v2/platform`) | Admin API v3 (`/api/v3/admin`), through this client |
| OAuth client-credentials token as `Authorization: Bearer` | Secret key `sk_...` in `X-Spree-Api-Key` (`secretKey` option), limited by its scopes |
| `include: 'variants,images'` | `expand: ['variants', 'media']` (dot paths, up to 4 levels) |
| `per_page` | `limit` |
| `filter[name]=...` | Ransack predicates as flat keys: `{ name_cont: 'shirt', status_eq: 'active' }`; ones the typed params do not list go under `q` |
| JSON:API `data.attributes`, `included`, `relationships` | Flat objects; expanded associations are inline |
| Numeric ids | Prefixed string ids such as `prod_86Rf07xd4z`, `or_...`, `variant_...`, also in filters (`customer_id_eq: 'cust_...'`). Never cast them |
| Taxons, taxonomies | `client.categories` |
| Shipments | `client.orders.fulfillments` |
| `order.state`, `payment_state`, `shipment_state` | `status`, `payment_status`, `fulfillment_status` |
| `product.images` | `client.media`, `product.media` with `expand: ['media']` |
| Permission sets in code | Roles are data: `client.roles`, `client.permissions` |

## Conventions that cause most mistakes

- Paginated list calls return `{ data, meta }`; `meta` has `page`, `limit`, `count`, `pages`, `next`, `previous`. Some lists return `{ data }` only (`tags.list`, the `types` and `ruleTypes` lookups, a seller's team), and `locales.list` returns a bare array. Check the return type.
- A failed request throws `SpreeError` (exported from this package) with `code` (stable, machine-readable), `status` (HTTP), `message` and `details`. On a 422, `details` maps each field to a list of `{ code, message, … }` objects.
- Money is a decimal string such as `"129.99"`, never a float, in responses and in params; a number in params is refused with `invalid_money_format`. Do not `parseFloat` it; use the exported `formatMoney`, `sumMoney`, `compareMoney`, `multiplyMoney`.
- Sort with `sort: '-created_at'` (a leading `-` is descending); trim fields with `fields: ['name', 'status']`.
- Subpath exports: `@spree/admin-sdk/types` (entity and param types) and `@spree/admin-sdk/zod` (Zod schemas, needs `zod`). Webhook signature helpers are in `@spree/sdk/webhooks`.

## Where to look things up

- The installed types: `dist/index.d.ts`. Each method and field there is the current truth.
- `node_modules/@spree/docs/dist/`, when the project has the `@spree/docs` package: the full docs as Markdown and the OpenAPI specs.
- https://spreecommerce.org/docs/llms.txt lists every docs page. Add `.md` to any docs URL for its Markdown.
- The Admin API OpenAPI spec: https://spreecommerce.org/docs/api-reference/admin.yaml
