import type { Client } from '@spree/sdk'
import { createClient } from '@spree/sdk'
import type { StoreMcpHandlerOptions } from '../src/store'
import { createStoreMcpHandler } from '../src/store'

export const AGENT_IP = '203.0.113.7'
export const STORE_RECORD = { id: 'store_1', name: 'Test Store', server_side_key: true }

/** A handler as the Store API lists it on a payment method. */
export const HANDLER = {
  name: 'com.example.payments',
  id: 'example_pm_1',
  version: '2026-08-25',
  spec: 'https://example.test/spec',
  schema: 'https://example.test/schema.json',
  config: { merchant: 'acct_1' },
  instruments: [{ type: 'card' }, { type: 'wallet', config: { merchant: 'w_1' } }],
}
const { name: _, instruments, ...declared } = HANDLER
/** The same handler as an agent is offered it. */
export const OFFERED_HANDLER = { ...declared, available_instruments: instruments }

export interface Call {
  method: string
  path: string
  query: URLSearchParams
  headers: Headers
  body?: any
}

type Reply = unknown | Response | ((call: Call) => unknown | Response)

/**
 * A Store API stub. Routes are keyed "GET /products/prod_1", matched on the
 * decoded path below /api/v3/store, and answer JSON with status 200 unless
 * they return a Response.
 */
export function stubApi(routes: Record<string, Reply> = {}) {
  const calls: Call[] = []
  const table: Record<string, Reply> = {
    'GET /store': STORE_RECORD,
    'GET /agent_payment_methods': { data: [] },
    ...routes,
  }

  const fetch = async (input: RequestInfo | URL, init?: RequestInit): Promise<Response> => {
    const url = new URL(
      typeof input === 'string' ? input : input instanceof URL ? input.href : input.url,
    )
    const path = url.pathname.replace(/^\/api\/v3\/store/, '')
    const call: Call = {
      method: init?.method ?? 'GET',
      path,
      query: url.searchParams,
      headers: new Headers(init?.headers),
      body: typeof init?.body === 'string' ? JSON.parse(init.body) : undefined,
    }
    calls.push(call)
    if (init?.signal?.aborted) throw init.signal.reason

    const key = `${call.method} ${decodeURIComponent(path)}`
    if (!(key in table)) return apiError(404, 'record_not_found', `No route for ${key}`)

    const route = table[key]
    const reply = await (typeof route === 'function'
      ? (route as (call: Call) => unknown)(call)
      : route)
    return reply instanceof Response ? reply : Response.json(reply)
  }

  const client = createClient({
    baseUrl: 'https://api.example.test',
    publishableKey: 'pk_server',
    retry: false,
    fetch: fetch as typeof globalThis.fetch,
  })
  return { client, calls, routes: table }
}

export function apiError(status: number, code: string, message: string, headers: HeadersInit = {}) {
  return Response.json({ error: { code, message } }, { status, headers })
}

export function page(data: unknown[], meta: Record<string, unknown> = {}) {
  return { data, meta: { page: 1, limit: 25, count: data.length, pages: 1, next: null, ...meta } }
}

export function handlerFor(
  client: Client,
  options: Partial<Omit<StoreMcpHandlerOptions, 'client'>> = {},
) {
  return createStoreMcpHandler({ client, getCallerAddress: () => AGENT_IP, ...options })
}

let nextId = 1

export function rpc(method: string, params: unknown = {}, headers: HeadersInit = {}): Request {
  return new Request('https://shop.example.test/mcp', {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      accept: 'application/json, text/event-stream',
      ...headers,
    },
    body: JSON.stringify({ jsonrpc: '2.0', id: nextId++, method, params }),
  })
}

/** Calls one tool through the handler and answers the JSON-RPC result. */
export async function callTool(
  handler: (request: Request) => Promise<Response>,
  name: string,
  args: Record<string, unknown> = {},
  headers: HeadersInit = {},
) {
  const response = await handler(rpc('tools/call', { name, arguments: args }, headers))
  const body = (await response.json()) as {
    result?: {
      content: Array<{ type: string; text: string }>
      structuredContent?: Record<string, any>
      isError?: boolean
    }
    error?: { code: number; message: string }
  }
  return { status: response.status, ...body, text: body.result?.content[0]?.text }
}

/** A Store API product with its variants, option types, option values and categories expanded. */
export function productJson(overrides: Record<string, unknown> = {}) {
  const color = { id: 'opt_color', name: 'color', label: 'Color' }
  const size = { id: 'opt_size', name: 'size', label: 'Size' }
  const blue = optionValue('optval_blue', 'Blue', color)
  const red = optionValue('optval_red', 'Red', color)
  const small = optionValue('optval_s', 'S', size)

  return {
    id: 'prod_1',
    slug: 'linen-shirt',
    name: 'Linen Shirt',
    description: 'A shirt.',
    description_html: '<p>A shirt.</p>',
    storefront_url: 'https://shop.example.test/products/linen-shirt',
    thumbnail_url: 'https://cdn.example.test/shirt.jpg',
    tags: ['summer'],
    default_variant_id: 'variant_master',
    buy_box_variant_id: 'variant_red',
    categories: [{ id: 'ctg_shirts', name: 'Shirts' }],
    option_types: [color, size],
    option_values: [blue, red, small],
    default_variant: variant('variant_master', { options_text: '', option_values: [] }),
    variants: [
      variant('variant_blue', {
        options_text: 'Color: Blue, Size: S',
        option_values: [blue, small],
      }),
      variant('variant_red', {
        options_text: 'Color: Red, Size: S',
        option_values: [red, small],
        price: { amount: '30.00', currency: 'USD' },
        original_price: null,
        in_stock: false,
        backorderable: true,
      }),
    ],
    ...overrides,
  }
}

function optionValue(id: string, label: string, type: { id: string; name: string; label: string }) {
  return {
    id,
    name: label.toLowerCase(),
    label,
    option_type_id: type.id,
    option_type_name: type.name,
    option_type_label: type.label,
  }
}

function variant(id: string, overrides: Record<string, unknown>) {
  return {
    id,
    sku: `SKU-${id}`,
    purchasable: true,
    in_stock: true,
    backorderable: false,
    preorder: false,
    thumbnail_url: null,
    price: { amount: '25.00', currency: 'USD' },
    original_price: { amount: '40.00', currency: 'USD' },
    ...overrides,
  }
}
