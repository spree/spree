# @spree/sdk — notes for coding agents

`@spree/sdk` is the TypeScript client for the Store API v3 of Spree Commerce 6: catalog, carts, checkout and customer accounts for storefronts. Spree 6 is headless and differs greatly from Spree 4 and 5, so older tutorials, the `@spree/storefront-api-v2-sdk` package and names you remember are usually wrong. Check every name against the types in `dist/` before you use it.

## Create a client

```ts
import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com', // the Spree server, without /api/v3/store
  publishableKey: 'pk_xxx',          // public key, sent as X-Spree-Api-Key
  // optional: locale, currency, country, channel, retry, fetch
})
```

Per-request options are the last argument of most methods: `token` (customer JWT, from `client.auth.login`), `spreeToken` (a guest cart's `cart.token`), `locale`, `currency`, `country`, `channel`, `idempotencyKey`, `headers`.

`flows/checkout.ts` in this package is a guest checkout from an empty cart to a placed order. A directly paid method finishes in one call; a gateway stops at the payment session, the browser confirms it, and a second call completes the session and the cart.

## If you remember this → use this

| If you remember this | Use this |
| --- | --- |
| `@spree/storefront-api-v2-sdk`, `makeClient({ host })` | `@spree/sdk`, `createClient({ baseUrl, publishableKey })` |
| `client.cart.*`, `client.checkout.*`, `client.orders.lineItems.*` | `client.carts.*`. A cart holds the whole checkout: `carts.items.create/update/delete`, `carts.update` (email, addresses), `carts.fulfillments.update` (delivery rate), `carts.payments.create` or `carts.paymentSessions.*`, then `carts.complete`, which creates the order |
| `checkout.orderNext`, `checkout.advance`, checkout states | There are no steps to advance. `cart.requirements` lists what is still missing |
| `orderToken` / `order_token` | `spreeToken: cart.token` |
| `bearerToken` | `token` (the customer JWT) |
| `response.success()`, `response.isFail()` | Methods return the data and throw `SpreeError` on failure |
| `include: 'variants,images'` | `expand: ['variants', 'media']` (dot paths, up to 4 levels) |
| `per_page` | `limit` |
| `filter[name]=...` | Flat Ransack predicates: `{ name_cont: 'shirt' }`; unlisted ones under `q` |
| JSON:API `data.attributes`, `included`, `relationships` | Flat objects; expanded associations are inline |
| Numeric ids | Prefixed string ids such as `prod_86Rf07xd4z`, `variant_...`, `cart_...`, `or_...`. Never cast them |
| `StoreProduct`, `StoreOrder`, `StoreLineItem`, `StoreVariant`, `StoreImage` | `Product`, `Order`, `LineItem`, `Variant`, `Media` (also `Cart`, `Category`) |
| `product.images`, an image's `styles[].url` | `product.thumbnail_url` on every product; `product.media` and `product.primary_media` with `expand`. A `Media` has `original_url`, `large_url`, `small_url` and others, no `url` |
| Taxons, taxonomies, `filter[taxons]` | `client.categories`, `product.categories` (with `expand`), filter `in_categories` |
| Shipments, shipping rates, `selected_shipping_rate_id` | `cart.fulfillments`, `fulfillment.delivery_rates`, `selected_delivery_rate_id` |
| `order.state`, `payment_state`, `shipment_state` | `payment_status`, `fulfillment_status` |
| `price` and `display_price` on the product, `amount_in_cents` | `product.price.amount`, a decimal string; format it with `formatMoney` |

## Conventions that cause most mistakes

- Paginated list calls return `{ data, meta }`; `meta` has `page`, `limit`, `count`, `pages`, `next`, `previous`. Short fixed lists (`countries`, `currencies`, `locales`, `markets`, `policies`, `deliveryMethods`) return `{ data }` only. Check the return type.
- A failed request throws `SpreeError` (exported from this package) with `code` (stable, machine-readable), `status` (HTTP), `message`, and `details` (per-field message strings on a 422).
- Money is a decimal string such as `"129.99"`, never a float. Do not `parseFloat` it; use the exported `formatMoney`, `sumMoney`, `compareMoney`, `multiplyMoney`. The `display_*` fields are deprecated.
- Custom fields come only with `expand: ['custom_fields']`, as a list. Read one with the exported `getCustomField(record, 'brand')?.display_value`: a key without a namespace matches any namespace, `custom` first; `display_value` is plain text for every field type.
- `carts.update`, `carts.items.*`, `carts.fulfillments.update` and the discount code, gift card and store credit calls answer with the whole updated cart, so keep the latest one instead of fetching again. `carts.payments.create` answers with the payment, `carts.paymentSessions.*` with the session.
- Pay last: a payment's amount defaults to the cart total at that moment, so choose delivery first.
- `carts.complete` and `orders.get` return an `Order` or, in a marketplace, an `OrderGroup` with one order per seller. Narrow with `isOrderGroup`.
- Subpath exports: `@spree/sdk/types` (entity and param types), `@spree/sdk/zod` (Zod schemas, needs `zod`), `@spree/sdk/webhooks` (`verifyWebhookSignature`, `constructWebhookEvent`, `WebhookEvent`; Node only).

## Where to look things up

- The installed types: `dist/index.d.ts`. Each method and field there is the current truth.
- `node_modules/@spree/docs/dist/`, when the project has the `@spree/docs` package: the full docs as Markdown and the OpenAPI specs.
- https://spreecommerce.org/docs/llms.txt lists every docs page. Add `.md` to any docs URL for its Markdown.
- The Store API OpenAPI spec: https://spreecommerce.org/docs/api-reference/store.yaml
- Moving from API v2: https://spreecommerce.org/docs/api-reference/store-api/migrating-from-storefront-api-v2
