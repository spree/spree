# @spree/agent-tools

The store MCP server for shoppers' AI agents. It answers agents at your storefront's `/mcp` with the [Universal Commerce Protocol](https://ucp.dev) (UCP) catalog tools and Spree's own read tools, all over the Spree Store API.

It runs inside your storefront's server on Node.js 20.3 or later. It imports no framework: the handler takes a standard `Request` and answers with a `Response`, so Next.js, Remix, Hono or a plain Node.js server can mount it.

## Install

```bash
npm install @spree/agent-tools @spree/sdk
```

## Mount it

The handler needs a Store API client created with the storefront's **server-side** publishable key and with retries turned off. A tool makes a fixed number of calls, and a Store API `429` goes straight back to the agent with its `Retry-After`.

```ts
// app/mcp/route.ts (Next.js)
import { createAgentToolsHandler } from '@spree/agent-tools'
import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: process.env.SPREE_API_URL!,
  publishableKey: process.env.SPREE_PUBLISHABLE_KEY!,
  retry: false,
})

const handler = createAgentToolsHandler({
  client,
  // The agent's address as a proxy you trust reported it (the rightmost
  // trusted hop), never a header the agent wrote.
  getCallerAddress: (request) => callerAddress(request),
})

export const POST = handler
export const GET = handler
export const DELETE = handler
```

`createAgentToolsHandler` takes:

| Option | What it is |
| --- | --- |
| `client` | A `@spree/sdk` client, created with `retry: false` and the storefront's server-side publishable key |
| `getCallerAddress` | Returns the agent's IP address. It is sent as `X-Spree-Buyer-IP` on every Store API call and is the agent's rate limit key |
| `channel` | Optional. The channel the storefront uses for a guest on its default surface. Never a gated surface's, such as wholesale |
| `maxBodyBytes` | Optional. The largest request body accepted, in bytes. Set it when your Store API takes less than its default of 100 KB; it cannot be higher |

## Serve the store's profile

Agents find the store at `/.well-known/ucp`. `serveUcpProfile` answers that request with the profile built from the store record. It answers:

- `404` when the store has no storefront URL setting, or when the client's key is not server-side
- the Store API's `429` with its `Retry-After`, when the read is rate limited
- `502` when the Store API cannot be read

```ts
// app/.well-known/ucp/route.ts (Next.js)
import { serveUcpProfile } from '@spree/agent-tools'

export function GET() {
  return serveUcpProfile({ client })
}
```

`buildUcpProfile` returns the profile itself, or `null`, for a host that builds its own response.

The profile names `<storefront URL setting>/mcp` as the endpoint. Set the storefront URL in the dashboard under Settings → Storefront.

## Tools

Every tool only reads.

| Tool | What it does |
| --- | --- |
| `search_catalog` | UCP catalog search: words, categories, price, option values and stock |
| `lookup_catalog` | UCP catalog lookup: up to ten products by product id, variant id or handle |
| `get_product` | One product in full, with every variant that can be bought |
| `get_product_filters` | What a search can be narrowed by, with counts |
| `list_categories`, `get_category` | How the catalog is organized |
| `list_collections`, `get_collection` | The collections the store curates |
| `get_store` | The store's public details |
| `list_policies`, `get_policy` | Returns, shipping, privacy and terms |
| `list_markets` | Where the store sells, in which currencies and languages |
| `list_delivery_methods` | How orders can arrive |

UCP tools answer amounts as integers in the currency's minor units. The other tools answer with the Store API's own records.

## What the handler refuses

| Request | Answer |
| --- | --- |
| `GET`, `DELETE` or any method but `POST` | `405` |
| An `Authorization` header (signing in is not offered yet) | `400` |
| A JSON-RPC batch | `400` |
| A body over 100 KB | `413` |
| Any request, when the Store API refuses the client's key or reports it is not server-side | `502`, with the reason in the server's log |
| A tool call the Store API rate limits | `429` with the Store API's `Retry-After` |

The handler never sends on an `X-Spree-*` header, a cookie or a credential from the agent.

## Documentation

- [Store MCP server](https://spreecommerce.org/docs/developer/mcp/store)
- [Store API](https://spreecommerce.org/docs/api-reference/store-api)

## License

MIT
