import { createClient } from '@spree/sdk'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { buildUcpProfile, createStoreMcpHandler } from '../src/store'
import { MAX_BODY_BYTES, REQUEST_TIMEOUT_MS } from '../src/store/handler'
import {
  AGENT_IP,
  apiError,
  type Call,
  callTool,
  handlerFor,
  page,
  rpc,
  STORE_RECORD,
  stubApi,
} from './support'

beforeEach(() => {
  vi.spyOn(console, 'error').mockImplementation(() => {})
})

afterEach(() => {
  vi.restoreAllMocks()
})

/** Makes the request's 30-second limit run out after 10 ms; Node's AbortSignal.timeout ignores fake timers. */
function expireRequestDeadlineSoon() {
  const timeout = AbortSignal.timeout.bind(AbortSignal)
  vi.spyOn(AbortSignal, 'timeout').mockImplementation((ms) =>
    timeout(ms === REQUEST_TIMEOUT_MS ? 10 : ms),
  )
}

describe('createStoreMcpHandler', () => {
  it('refuses a client that retries', () => {
    const client = createClient({ baseUrl: 'https://api.example.test', publishableKey: 'pk' })
    expect(() => createStoreMcpHandler({ client, getCallerAddress: () => AGENT_IP })).toThrow(
      /retry: false/,
    )
  })

  it('answers initialize as the store server', async () => {
    const { client } = stubApi()
    const response = await handlerFor(client)(
      rpc('initialize', {
        protocolVersion: '2025-06-18',
        capabilities: {},
        clientInfo: { name: 'test', version: '1' },
      }),
    )

    expect(response.status).toBe(200)
    const body = await response.json()
    expect(body.result.serverInfo).toMatchObject({
      name: 'spree-store',
      title: 'Test Store (Spree store)',
    })
    expect(body.result.capabilities.tools).toBeDefined()
    expect(body.result.instructions).toContain('Universal Commerce Protocol')
  })

  it('lists the tools in order, saying which of them change anything', async () => {
    const { client } = stubApi()
    const body = await (await handlerFor(client)(rpc('tools/list'))).json()

    const read = { readOnlyHint: true, destructiveHint: false, idempotentHint: true }
    const create = { readOnlyHint: false, destructiveHint: false, idempotentHint: false }
    const update = { readOnlyHint: false, destructiveHint: true, idempotentHint: true }
    const cancel = { readOnlyHint: false, destructiveHint: true, idempotentHint: true }
    expect(
      body.result.tools.map((tool: { name: string; annotations: unknown }) => [
        tool.name,
        tool.annotations,
      ]),
    ).toEqual(
      [
        ['search_catalog', read],
        ['lookup_catalog', read],
        ['get_product', read],
        ['create_cart', create],
        ['get_cart', read],
        ['update_cart', update],
        ['cancel_cart', cancel],
        ['create_checkout', create],
        ['get_checkout', read],
        ['update_checkout', update],
        ['complete_checkout', update],
        ['cancel_checkout', cancel],
        ['get_order', read],
        ['get_product_filters', read],
        ['list_categories', read],
        ['get_category', read],
        ['list_collections', read],
        ['get_collection', read],
        ['get_store', read],
        ['list_policies', read],
        ['get_policy', read],
        ['list_markets', read],
        ['list_delivery_methods', read],
      ].map(([name, hints]) => [name, { ...(hints as object), openWorldHint: false }]),
    )
  })

  describe('request rules', () => {
    it.each(['GET', 'DELETE', 'PUT'])('answers %s with 405', async (method) => {
      const { client, calls } = stubApi()
      const response = await handlerFor(client)(
        new Request('https://shop.example.test/mcp', { method }),
      )

      expect(response.status).toBe(405)
      expect(response.headers.get('allow')).toBe('POST')
      expect(calls).toHaveLength(0)
    })

    it('refuses an Authorization header with 400', async () => {
      const { client, calls } = stubApi()
      const response = await handlerFor(client)(
        rpc('tools/list', {}, { authorization: 'Bearer abc' }),
      )

      expect(response.status).toBe(400)
      expect((await response.json()).error).toMatchObject({ code: 'invalid_request' })
      expect(calls).toHaveLength(0)
    })

    it('refuses a batch', async () => {
      const { client, calls } = stubApi()
      const response = await handlerFor(client)(
        new Request('https://shop.example.test/mcp', {
          method: 'POST',
          headers: { 'content-type': 'application/json' },
          body: JSON.stringify([
            { jsonrpc: '2.0', id: 1, method: 'tools/list' },
            { jsonrpc: '2.0', id: 2, method: 'tools/list' },
          ]),
        }),
      )

      expect(response.status).toBe(400)
      expect(await response.json()).toEqual({
        jsonrpc: '2.0',
        id: null,
        error: {
          code: -32600,
          message:
            'Batches are not supported on this endpoint. Send one JSON-RPC request at a time.',
        },
      })
      expect(calls).toHaveLength(0)
    })

    it('answers a notification with 202', async () => {
      const { client } = stubApi()
      const response = await handlerFor(client)(
        new Request('https://shop.example.test/mcp', {
          method: 'POST',
          headers: {
            'content-type': 'application/json',
            accept: 'application/json, text/event-stream',
          },
          body: JSON.stringify({ jsonrpc: '2.0', method: 'notifications/initialized' }),
        }),
      )

      expect(response.status).toBe(202)
    })

    it('refuses a body over the size limit with 413', async () => {
      const { client, calls } = stubApi()
      const response = await handlerFor(client)(
        new Request('https://shop.example.test/mcp', {
          method: 'POST',
          headers: { 'content-type': 'application/json' },
          body: JSON.stringify({
            jsonrpc: '2.0',
            id: 1,
            method: 'tools/list',
            params: { pad: 'x'.repeat(MAX_BODY_BYTES) },
          }),
        }),
      )

      expect(response.status).toBe(413)
      expect(calls).toHaveLength(0)
    })

    it('answers a body that is not JSON with a parse error', async () => {
      const { client } = stubApi()
      const response = await handlerFor(client)(
        new Request('https://shop.example.test/mcp', { method: 'POST', body: '{nope' }),
      )

      expect(response.status).toBe(400)
      expect((await response.json()).error.code).toBe(-32700)
    })

    it('answers 500 when the caller address is not an IP', async () => {
      const { client, calls } = stubApi()
      const handler = createStoreMcpHandler({
        client,
        getCallerAddress: () => '203.0.113.7, 10.0.0.1',
      })

      expect((await handler(rpc('tools/list'))).status).toBe(500)
      expect(calls).toHaveLength(0)
    })
  })

  describe('Store API headers', () => {
    it('sends the agent address and channel on every call, and copies no X-Spree header from the agent', async () => {
      const { client, calls } = stubApi({ 'GET /markets': page([]) })
      const handler = handlerFor(client, { channel: 'online' })

      await callTool(handler, 'list_markets', {})
      await handler(
        rpc(
          'tools/call',
          { name: 'list_markets', arguments: {} },
          {
            'x-spree-buyer-ip': '198.51.100.1',
            'x-spree-channel': 'wholesale',
            'x-spree-api-key': 'pk_other',
            'x-spree-token': 'abc',
            'x-spree-currency': 'EUR',
            cookie: 'session=1',
          },
        ),
      )

      expect(calls.length).toBeGreaterThan(1)
      for (const call of calls) {
        expect(call.headers.get('x-spree-buyer-ip')).toBe(AGENT_IP)
        expect(call.headers.get('x-spree-channel')).toBe('online')
        expect(call.headers.get('x-spree-api-key')).toBe('pk_server')
        expect(call.headers.has('x-spree-token')).toBe(false)
        expect(call.headers.has('x-spree-currency')).toBe(false)
        expect(call.headers.has('cookie')).toBe(false)
      }
    })
  })

  describe('the package key', () => {
    it.each([401, 403])(
      'answers 502 when the Store API refuses the key with %s',
      async (status) => {
        const { client } = stubApi({ 'GET /store': apiError(status, 'invalid_token', 'Bad key') })
        const response = await handlerFor(client)(rpc('tools/list'))

        expect(response.status).toBe(502)
        expect(console.error).toHaveBeenCalledWith(expect.stringContaining('refused'))
      },
    )

    it('answers 502 when the key is not server-side', async () => {
      const { client } = stubApi({ 'GET /store': { ...STORE_RECORD, server_side_key: false } })
      const response = await handlerFor(client)(rpc('tools/list'))

      expect(response.status).toBe(502)
      expect(console.error).toHaveBeenCalledWith(expect.stringContaining('server-side'))
    })

    it('refuses a body over a lower limit the host sets', async () => {
      const { client } = stubApi()
      const handler = createStoreMcpHandler({
        client,
        getCallerAddress: () => AGENT_IP,
        maxBodyBytes: 64,
      })

      const response = await handler(rpc('tools/list', { padding: 'x'.repeat(100) }))

      expect(response.status).toBe(413)
    })

    it('refuses a body limit above the Store API default', () => {
      const { client } = stubApi()

      expect(() =>
        createStoreMcpHandler({
          client,
          getCallerAddress: () => AGENT_IP,
          maxBodyBytes: MAX_BODY_BYTES + 1,
        }),
      ).toThrow(RangeError)
    })

    it('stops waiting for the key check when the request runs out of time', async () => {
      const client = {
        retryEnabled: false,
        store: { get: () => new Promise(() => {}) },
      } as unknown as Parameters<typeof handlerFor>[0]
      expireRequestDeadlineSoon()

      const response = await handlerFor(client)(rpc('tools/list'))

      expect(response.status).toBe(504)
    })

    it('stops waiting for the caller address when the request runs out of time', async () => {
      const { client } = stubApi()
      expireRequestDeadlineSoon()
      const handler = createStoreMcpHandler({
        client,
        getCallerAddress: () => new Promise(() => {}),
      })

      const response = await handler(rpc('tools/list'))

      expect(response.status).toBe(504)
    })

    it('answers 408 when the body is still arriving at the deadline, even if the stream never closes', async () => {
      const { client } = stubApi()
      expireRequestDeadlineSoon()
      const body = new ReadableStream({
        // Neither sends the rest of the body nor settles its own cancellation.
        cancel: () => new Promise(() => {}),
      })
      const request = new Request('https://shop.example.test/mcp', {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body,
        // @ts-expect-error Node's fetch needs it for a streamed body.
        duplex: 'half',
      })

      const response = await handlerFor(client)(request)

      expect(response.status).toBe(408)
    })

    it('reads the store record once for many requests', async () => {
      const { client, calls } = stubApi()
      const handler = handlerFor(client)
      await Promise.all([handler(rpc('tools/list')), handler(rpc('tools/list'))])
      await handler(rpc('tools/list'))

      expect(calls.filter((call) => call.path === '/store')).toHaveLength(1)
    })

    it('turns a sign-in request inside a tool into a tool result', async () => {
      const { client } = stubApi({
        'GET /categories': apiError(401, 'authentication_required', 'Sign in'),
      })
      const result = await callTool(handlerFor(client), 'list_categories', {})

      expect(result.status).toBe(200)
      expect(result.result?.isError).toBe(true)
      expect(result.text).toContain('signed-in shoppers')
    })

    it('turns a record the shopper may not read into a tool result', async () => {
      const { client } = stubApi({
        'GET /policies/pol_1': apiError(403, 'access_denied', 'Not here'),
      })
      const result = await callTool(handlerFor(client), 'get_policy', { id: 'pol_1' })

      expect(result.status).toBe(200)
      expect(result.result?.isError).toBe(true)
      expect(result.text).toBe('Not here')
    })

    it.each([
      [401, 'invalid_token'],
      [403, 'channel_inactive'],
    ])(
      'answers 502 and reads the key again when a tool finds it refused (%i %s)',
      async (status, code) => {
        const { client, calls } = stubApi({ 'GET /categories': apiError(status, code, 'No') })
        const handler = handlerFor(client)
        const result = await callTool(handler, 'list_categories', {})

        expect(result.status).toBe(502)
        expect(console.error).toHaveBeenCalledWith(expect.stringContaining(code))

        await handler(rpc('tools/list'))
        expect(calls.filter((call) => call.path === '/store')).toHaveLength(2)
      },
    )

    it('does not keep a key check that finished after a tool found the key refused', async () => {
      let answerCategories: (reply: Response) => void = () => {}
      let answerStore: () => void = () => {}
      let storeReads = 0
      const { client, calls } = stubApi({
        'GET /store': () => {
          storeReads += 1
          // The second read is held until the tool has found the key refused.
          return storeReads === 2
            ? new Promise((resolve) => {
                answerStore = () => resolve(STORE_RECORD)
              })
            : STORE_RECORD
        },
        'GET /categories': () =>
          new Promise<Response>((resolve) => {
            answerCategories = resolve
          }),
      })
      const handler = handlerFor(client)
      const now = Date.now()

      const toolCall = callTool(handler, 'list_categories', {})
      await vi.waitFor(() => expect(calls.some((call) => call.path === '/categories')).toBe(true))
      vi.spyOn(Date, 'now').mockReturnValue(now + 31_000)
      const heldCheck = handler(rpc('tools/list'))
      await vi.waitFor(() => expect(storeReads).toBe(2))

      answerCategories(apiError(401, 'invalid_token', 'No'))
      expect((await toolCall).status).toBe(502)
      answerStore()
      await heldCheck

      await handler(rpc('tools/list'))
      expect(storeReads).toBe(3)
    })

    it('does not let an older key check replace a newer refusal', async () => {
      let answerOwnRead: () => void = () => {}
      const { client, calls } = stubApi({
        'GET /store': (call: Call) => {
          const ip = call.headers.get('x-spree-buyer-ip')
          if (ip === '198.51.100.1') return apiError(429, 'rate_limit_exceeded', 'Slow down')
          // The second agent's own read was let in before the key was revoked, and answers last.
          if (ip === '198.51.100.2')
            return new Promise((resolve) => {
              answerOwnRead = () => resolve(STORE_RECORD)
            })
          return apiError(401, 'invalid_token', 'Revoked')
        },
      })
      const handler = createStoreMcpHandler({
        client,
        getCallerAddress: (request) => request.headers.get('x-test-ip'),
      })
      const from = (ip: string) => rpc('tools/list', {}, { 'x-test-ip': ip })

      const first = handler(from('198.51.100.1'))
      const second = handler(from('198.51.100.2'))
      await first
      await vi.waitFor(() => expect(calls.filter((call) => call.path === '/store')).toHaveLength(2))
      expect((await handler(from('198.51.100.3'))).status).toBe(502)
      answerOwnRead()
      await second

      expect((await handler(from('198.51.100.4'))).status).toBe(502)
      expect(calls.filter((call) => call.path === '/store')).toHaveLength(3)
    })

    it('drops the kept UCP profile when the key is not server-side', async () => {
      let serverSide = true
      const { client, calls } = stubApi({
        'GET /store': () => ({
          ...STORE_RECORD,
          storefront_url: 'https://shop.example.test',
          server_side_key: serverSide,
        }),
      })
      expect(await buildUcpProfile({ client })).not.toBeNull()
      serverSide = false
      await handlerFor(client)(rpc('tools/list'))

      expect(await buildUcpProfile({ client })).toBeNull()
      expect(calls.filter((call) => call.path === '/store')).toHaveLength(3)
    })

    it('drops the kept UCP profile when a tool finds the key refused', async () => {
      const { client, calls } = stubApi({
        'GET /store': { ...STORE_RECORD, storefront_url: 'https://shop.example.test' },
        'GET /categories': apiError(401, 'invalid_token', 'No'),
      })
      await buildUcpProfile({ client })
      await callTool(handlerFor(client), 'list_categories', {})
      await buildUcpProfile({ client })

      expect(calls.filter((call) => call.path === '/store')).toHaveLength(3)
    })
  })

  describe('rate limits', () => {
    it("does not pass one agent's 429 on the store record to another agent", async () => {
      const { client, calls } = stubApi({
        'GET /store': (call: Call) =>
          call.headers.get('x-spree-buyer-ip') === '198.51.100.1'
            ? apiError(429, 'rate_limit_exceeded', 'Slow down', { 'Retry-After': '40' })
            : STORE_RECORD,
      })
      const handler = createStoreMcpHandler({
        client,
        getCallerAddress: (request) => request.headers.get('x-test-ip'),
      })

      const [limited, fresh] = await Promise.all([
        handler(rpc('tools/list', {}, { 'x-test-ip': '198.51.100.1' })),
        handler(rpc('tools/list', {}, { 'x-test-ip': AGENT_IP })),
      ])

      expect(limited.status).toBe(429)
      expect(fresh.status).toBe(200)
      expect(calls.filter((call) => call.path === '/store')).toHaveLength(2)
    })

    it('answers a Store API 429 with its Retry-After', async () => {
      const { client } = stubApi({
        'GET /markets': apiError(429, 'rate_limit_exceeded', 'Slow down', {
          'Retry-After': '17',
          'X-RateLimit-Limit': '300',
          'X-Other': 'nope',
        }),
      })
      const response = await handlerFor(client)(
        rpc('tools/call', { name: 'list_markets', arguments: {} }),
      )

      expect(response.status).toBe(429)
      expect(response.headers.get('retry-after')).toBe('17')
      expect(response.headers.get('x-ratelimit-limit')).toBe('300')
      expect(response.headers.has('x-other')).toBe(false)
    })

    it('answers a 429 on the store record with its Retry-After', async () => {
      const { client } = stubApi({
        'GET /store': apiError(429, 'rate_limit_exceeded', 'Slow down', { 'Retry-After': '5' }),
      })
      const response = await handlerFor(client)(rpc('tools/list'))

      expect(response.status).toBe(429)
      expect(response.headers.get('retry-after')).toBe('5')
    })
  })

  describe('the 2026-07-28 protocol revision', () => {
    const modern = (name: string) =>
      new Request('https://shop.example.test/mcp', {
        method: 'POST',
        headers: {
          'content-type': 'application/json',
          accept: 'application/json, text/event-stream',
          'mcp-protocol-version': '2026-07-28',
          'mcp-method': 'tools/call',
          'mcp-name': name,
        },
        body: JSON.stringify({
          jsonrpc: '2.0',
          id: 1,
          method: 'tools/call',
          params: {
            name,
            arguments: {},
            _meta: {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientInfo': { name: 'test', version: '1' },
              'io.modelcontextprotocol/clientCapabilities': {},
            },
          },
        }),
      })

    it('answers a tool call as one JSON body', async () => {
      const { client } = stubApi({ 'GET /markets': page([{ id: 'mkt_1' }]) })
      const response = await handlerFor(client)(modern('list_markets'))

      expect(response.status).toBe(200)
      expect(response.headers.get('content-type')).toContain('application/json')
      expect((await response.json()).result.structuredContent.records).toEqual([{ id: 'mkt_1' }])
    })

    it('answers a Store API 429 with its Retry-After', async () => {
      const { client } = stubApi({
        'GET /markets': apiError(429, 'rate_limit_exceeded', 'Slow down', { 'Retry-After': '9' }),
      })
      const response = await handlerFor(client)(modern('list_markets'))

      expect(response.status).toBe(429)
      expect(response.headers.get('retry-after')).toBe('9')
    })
  })

  it('reads errors from another copy of the SDK', async () => {
    class SpreeError extends Error {
      name = 'SpreeError'
      constructor(
        message: string,
        readonly status: number,
        readonly code: string,
      ) {
        super(message)
      }
    }
    const client = {
      retryEnabled: false,
      store: { get: async () => STORE_RECORD },
      markets: {
        list: async () => {
          throw new SpreeError('Not in this channel', 403, 'access_denied')
        },
      },
    } as unknown as Parameters<typeof handlerFor>[0]

    const result = await callTool(handlerFor(client), 'list_markets', {})
    expect(result.text).toBe('Not in this channel')
  })

  describe('tools/call', () => {
    it('answers an unknown tool with a protocol error', async () => {
      const { client } = stubApi()
      const result = await callTool(handlerFor(client), 'delete_everything', {})

      expect(result.error?.code).toBe(-32602)
    })

    it('names a missing argument', async () => {
      const { client, calls } = stubApi()
      const result = await callTool(handlerFor(client), 'get_policy', {})

      expect(result.result?.isError).toBe(true)
      expect(result.text).toBe('Missing argument: id.')
      expect(calls.filter((call) => call.path !== '/store')).toHaveLength(0)
    })

    it('names a required argument sent as null as missing', async () => {
      const { client, calls } = stubApi()
      const result = await callTool(handlerFor(client), 'get_policy', { id: null })

      expect(result.text).toBe('Missing argument: id.')
      expect(calls.filter((call) => call.path !== '/store')).toHaveLength(0)
    })

    it('names an argument of the wrong type', async () => {
      const { client } = stubApi()
      const result = await callTool(handlerFor(client), 'list_categories', { limit: 'ten' })

      expect(result.text).toBe("limit must be an integer, as this tool's input schema describes.")
    })

    it('names an unknown argument', async () => {
      const { client } = stubApi()
      const result = await callTool(handlerFor(client), 'list_markets', { country: 'DE' })

      expect(result.text).toBe('Unknown argument: country.')
    })

    it('answers when the Store API does not', async () => {
      const { client } = stubApi({
        'GET /markets': () => {
          throw new TypeError('fetch failed')
        },
      })
      const result = await callTool(handlerFor(client), 'list_markets', {})

      expect(result.result?.isError).toBe(true)
      expect(result.text).toContain('Try again')
    })
  })
})
