# @spree/mcp

Spree's MCP servers. `@spree/mcp/store` is the store server for shoppers' AI agents. It answers agents at your storefront's `/mcp` with the [Universal Commerce Protocol](https://ucp.dev) (UCP) catalog, cart, checkout and order tools and Spree's own read tools, all over the Spree Store API.

It runs inside your storefront's server on Node.js 20.3 or later. Run that server in the same region as your Spree API: each tool makes up to three Store API calls (`complete_checkout` up to four), each a round trip, over connections kept open between calls. It imports no framework: the handler takes a standard `Request` and answers with a `Response`, so Next.js, Remix, Hono or a plain Node.js server can mount it.

## Install

```bash
npm install @spree/mcp @spree/sdk zod
```

## Mount it

The handler needs a Store API client created with the storefront's **server-side** publishable key and with retries turned off. A tool makes a fixed number of calls, and a Store API `429` goes straight back to the agent with its `Retry-After`.

```ts
// app/mcp/route.ts (Next.js)
import { createStoreMcpHandler } from '@spree/mcp/store'
import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: process.env.SPREE_API_URL!,
  publishableKey: process.env.SPREE_PUBLISHABLE_KEY!,
  retry: false,
})

const handler = createStoreMcpHandler({
  client,
  // The agent's address as a proxy you trust reported it (the rightmost
  // trusted hop), never a header the agent wrote.
  getCallerAddress: (request) => callerAddress(request),
})

export const POST = handler
export const GET = handler
export const DELETE = handler
```

`createStoreMcpHandler` takes:

| Option | What it is |
| --- | --- |
| `client` | A `@spree/sdk` client, created with `retry: false` and the storefront's server-side publishable key |
| `getCallerAddress` | Returns the agent's IP address. It is sent as `X-Spree-Buyer-IP` on every Store API call and is the agent's rate limit key |
| `channel` | Optional. The channel the storefront uses for a guest on its default surface. Never a gated surface's, such as wholesale |
| `maxBodyBytes` | Optional. The largest request body accepted, in bytes. Set it when your Store API takes less than its default of 100 KB; it cannot be higher |
| `checkoutPath` | Optional. Returns the path of your page that hands an assistant's cart to the shopper, with the cart's id and token in it, such as ``({ id, token }) => `/cart/resume?${new URLSearchParams({ id, token })}` ``. Your storefront URL setting goes in front of it. Tools read the link from `ctx.checkoutUrl`; without this option there is none |
| `orderPath` | Optional. Returns the path of your page that shows an order, from the id and token of the cart it came from, such as ``({ id, token }) => `/orders/view?${new URLSearchParams({ id, token })}` ``. The page reads the order with `orders.get(id, {}, { spreeToken: token })`. Agents get the link as the order's `permalink_url`, which UCP requires, and tools read it from `ctx.orderUrl`; without this option there is none |
| `tools` | Optional. The tools agents are offered: `defaultStoreTools` unless given |
| `context` | Optional. An object passed to every tool as `ctx.context` |

## Serve the store's profile

Agents find the store at `/.well-known/ucp`. `serveUcpProfile` answers that request with the profile built from the store record. It answers:

- `404` when the store has no storefront URL setting, or when the client's key is not server-side
- the Store API's `429` with its `Retry-After`, when the read is rate limited
- `502` when the Store API cannot be read

```ts
// app/.well-known/ucp/route.ts (Next.js)
import { serveUcpProfile } from '@spree/mcp/store'

export function GET() {
  return serveUcpProfile({ client })
}
```

The profile lists the store's public signing key in `keys`, when the store has one.

`buildUcpProfile` returns the profile itself, or `null`, for a host that builds its own response.

The profile names `<storefront URL setting>/mcp` as the endpoint. Set the storefront URL in the dashboard under Settings → Storefront.

## Report orders to agents

Your Spree API tells an agent when an order that began in it changes. Before it does, it posts the order to `/mcp/orders` on your storefront URL setting, and `serveUcpOrder` answers with the same order as a UCP order. The API puts the agent's own checkout id on that answer, signs it and posts it to the agent. Without this route, no order updates are sent.

```ts
// app/mcp/orders/route.ts (Next.js)
import { serveUcpOrder } from '@spree/mcp/store'

export { serveUcpOrder as POST }
```

It reads no order and needs no key: a caller only gets back the order it sent.

## Tools

An agent can fill a cart, start a checkout and enter the shopper's email, address, delivery option and discount codes. A checkout answers `incomplete` while the agent can still send something, with a message for each gap. Then the agent either pays with `complete_checkout`, when the checkout is `ready_for_complete`, or gives the shopper the `continue_url` of one that `requires_escalation`, and the shopper pays on your storefront.

An agent can pay once you turn agent payments on for a payment method that supports them. Its ways to pay are the handlers that both your store and the agent's own UCP profile list. An agent whose profile cannot be fetched is offered none, and still gets the checkout link.

A checkout links to the policies you have written, at `/policies/<slug>` on your storefront. The `continue_url` needs the `checkoutPath` option and the storefront URL setting: without both, a checkout the agent cannot pay says the shopper cannot finish it.

| Tool | What it does |
| --- | --- |
| `search_catalog` | UCP catalog search: words, categories, a collection, price, option values and stock, sorted newest, best selling, by price or by name |
| `lookup_catalog` | UCP catalog lookup: up to ten products by product id, variant id or handle |
| `get_product` | One product in full, with every variant that can be bought |
| `create_cart`, `get_cart`, `update_cart`, `cancel_cart` | A UCP cart of variants. An update replaces the whole list of lines |
| `create_checkout`, `get_checkout`, `update_checkout`, `cancel_checkout` | A UCP checkout, started from a cart or from a list of variants. A cart and its checkout share one id |
| `complete_checkout` | Pays for a checkout with one instrument from a payment provider and places its order. It needs an idempotency key, and the same call sent again never charges twice |
| `get_order` | The order a checkout became, with its shipments and tracking. It leaves out the shopper's details and address |
| `get_product_filters` | What a search can be narrowed by, with counts |
| `list_categories`, `get_category` | How the catalog is organized |
| `list_collections`, `get_collection` | The collections the store curates |
| `get_store` | The store's public details |
| `list_policies`, `get_policy` | Returns, shipping, privacy and terms |
| `list_markets` | Where the store sells, in which currencies and languages |
| `list_delivery_methods` | How orders can arrive |

UCP tools answer amounts as integers in the currency's minor units. The other tools answer with the Store API's own records.

The id an agent gets for a cart contains the cart's secret token, so treat it as a password and keep it out of your logs. The `checkoutPath` page must replace that token with `carts.rotateToken()` when the shopper continues, before it treats the cart as theirs: until then the agent can still read, change and cancel the cart. The handler records the agent on each cart it creates: its `User-Agent`, and the profile address it sent in `meta`. An agent that signs its calls is shown as verified: see [Signed calls](#signed-calls).

The `orderPath` page opens for whoever holds the link, and the agent holds it too. Do not show the shopper's name, email or address there without another check, such as asking for the order's email: `get_order` leaves them out for the same reason.

## Signed calls

An agent can sign its calls with [UCP message signatures](https://ucp.dev/2026-08-25/specification/signatures/). The handler checks the signature on checkout calls and on `create_cart` and `create_checkout`, against the keys in the agent's profile and against `<storefront URL setting>/mcp`, never the address the request arrived on. A signature that verifies marks the cart's agent as verified, and a bad one is refused. An unsigned call is served, and so is one whose profile cannot be fetched or that names no profile: neither counts as verified.

The profile is fetched over `https` from a public address only, checked as the connection opens. No redirect is followed, and the fetch has a time and a size limit. No option allows an internal address. This needs Node.js's own network modules, so edge runtimes are not supported.

A proxy in front of your storefront must pass the body and the `Signature`, `Signature-Input`, `Content-Digest`, `UCP-Agent` and `Idempotency-Key` headers on unchanged.

## Your own tools

`defineStoreTool` makes a tool from a name, a description, a Zod object schema for its arguments and a handler. The handler receives `{ store, meta, context, signal, agentProfile, canComplete, checkoutUrl, orderUrl, policyUrl }`, as the built-in tools do, and the parsed arguments. `signal` aborts when the agent's request is cancelled or times out. `defaultStoreTools` is a plain array, so you add a tool, leave one out or replace one by name:

```ts
import { createStoreMcpHandler, defaultStoreTools, defineStoreTool } from '@spree/mcp/store'
import { z } from 'zod'

const checkGiftWrap = defineStoreTool({
  name: 'check_gift_wrap',
  description: 'Says whether a product can be gift wrapped.',
  input: z.object({ product_id: z.string() }),
  handler: async ({ store }, { product_id }) => {
    const product = await store.products.get(product_id)
    return { product_id: product.id, gift_wrap: product.tags.includes('gift-wrap') }
  },
})

const handler = createStoreMcpHandler({
  client,
  getCallerAddress,
  tools: [...defaultStoreTools.filter((tool) => tool.name !== 'list_policies'), checkGiftWrap],
})
```

The handler throws when it is created for two tools with one name. To replace a built-in tool, leave it out of the list and add your own under its name. Without `complete_checkout`, a checkout with nothing missing hands the shopper the `continue_url`.

## What the handler refuses

| Request | Answer |
| --- | --- |
| `GET`, `DELETE` or any method but `POST` | `405` |
| An `Authorization` header (signing in is not offered yet) | `400` |
| A JSON-RPC batch | `400` |
| A body over 100 KB | `413` |
| Any request, when the Store API refuses the client's key or reports it is not server-side | `502`, with the reason in the server's log |
| A checkout call, or one that creates a cart, with a bad signature | `401` or `400`, with UCP's error code |
| A tool call the Store API rate limits | `429` with the Store API's `Retry-After` |

The handler never sends on an `X-Spree-*` header, a cookie or a credential from the agent.

## Testing

In the Spree monorepo, `pnpm test` runs the unit tests. The integration tests answer common shopper questions (the newest products, best sellers, something under a price, a color in stock, what is on sale, the returns policy, a category's products) and fill a cart and hand its checkout over, through the handler against a real Store API, with the tool calls an agent would make and no model. Each tool call must make at most three Store API calls. None of them pays: the unit tests cover paying, against a stubbed Store API.

They run against a worktree's Rails server and its sample data:

```bash
pnpm wt:dev    # in the worktree, if it is not running
cd packages/mcp
NODE_EXTRA_CA_CERTS=~/.portless/ca.pem pnpm test:integration
```

`SPREE_API_URL` points them at another server. The setup creates the publishable keys they use and, when no product has an available-on date, dates the sample products so "newest" has an order. To add a question, add an entry to `QUESTIONS` in `tests/integration/shopper-questions.test.ts`.

## Documentation

- [Store MCP server](https://spreecommerce.org/docs/developer/mcp/store)
- [Store API](https://spreecommerce.org/docs/api-reference/store-api)

## License

MIT
