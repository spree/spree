# @spree/seller-sdk — notes for coding agents

`@spree/seller-sdk` is the TypeScript client for the Seller API v3 of Spree Commerce 6: the marketplace API a seller uses to manage their own products, orders, fulfillments, returns and payouts. Spree 6 is headless and differs greatly from Spree 4 and 5, so older tutorials, marketplace extensions and names you remember are usually wrong. Check every name against the types in `dist/` before you use it.

## Create a client

```ts
import { createSellerClient } from '@spree/seller-sdk'

const client = createSellerClient({ baseUrl: 'https://your-store.com' }) // without /api/v3/seller

// A person signs in; the token is a seller token, never an admin one.
const { token } = await client.auth.login({ email: 'owner@example.com', password: '…' })
client.setToken(token)

// One person may act for several sellers: choose one before other calls.
const { sellers } = await client.me.get()
client.setSeller(sellers[0].id) // sent as X-Spree-Seller-Id
```

The config also takes `jwtToken` and `sellerId` directly, plus `retry`, `fetch` and `credentials`. There is no secret key: the Seller API always acts for a signed-in person.

## If you remember this → use this

| If you remember this | Use this |
| --- | --- |
| Vendors, a vendor panel, a multi-vendor extension | Sellers and this Seller API (`/api/v3/seller`); a seller's id looks like `sel_UkLWZg9DAJ` |
| `client.me()` | `client.me.get()` (the call form is deprecated) |
| `include: 'variants,images'` | `expand` (see below) |
| `per_page` | `limit` |
| `filter[name]=...` | Ransack predicates as flat keys: `{ name_cont: 'shirt' }`; ones the typed params do not list go under `q` |
| Numeric ids | Prefixed string ids such as `prod_86Rf07xd4z`, `or_...`. Never cast them |
| Shipments | `client.orders.fulfillments` |

## Conventions that cause most mistakes

- Paginated list calls return `{ data, meta }`; `meta` has `page`, `limit`, `count`, `pages`, `next`, `previous`. Short lists (an order's fulfillments, returns and claims, `team`, `countries`, the reasons) return `{ data }` only. Check the return type.
- `expand` is an array in list params (`expand: ['variants']`). Check each `get` signature: `products.get(id, expand)` takes a comma-separated string, while `orders.get(id, params)` takes `{ expand: [...] }`.
- A failed request throws `SpreeError` (exported from this package) with `code` (stable, machine-readable), `status` (HTTP), `message` and `details` (per-field message strings on a 422).
- On a 401, `client.onUnauthorized(handler)` can refresh the token with `client.auth.refresh()`, call `setToken`, and return `true` to retry the request.
- Money is a decimal string such as `"129.99"`, never a float, in responses and in params; a number in params is refused with `invalid_money_format`. Do not `parseFloat` it; use the exported `formatMoney`, `sumMoney`, `compareMoney`.
- Subpath exports: `@spree/seller-sdk/types` (entity and param types) and `@spree/seller-sdk/zod` (Zod schemas, needs `zod`).

## Where to look things up

- The installed types: `dist/index.d.ts`. Each method and field there is the current truth.
- `node_modules/@spree/docs/dist/`, when the project has the `@spree/docs` package: the full docs as Markdown and the OpenAPI specs.
- https://spreecommerce.org/docs/llms.txt lists every docs page. Add `.md` to any docs URL for its Markdown.
- The Seller API OpenAPI spec: https://spreecommerce.org/docs/api-reference/seller.yaml
