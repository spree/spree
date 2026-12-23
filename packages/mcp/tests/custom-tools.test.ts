import { describe, expect, it, vi } from 'vitest'
import { z } from 'zod'
import { createStoreMcpHandler, defaultStoreTools, defineStoreTool } from '../src/store'
import { REQUEST_TIMEOUT_MS } from '../src/store/handler'
import { INSTRUCTIONS } from '../src/store/server'
import { AGENT_IP, apiError, callTool, rpc, stubApi } from './support'

const giftWrap = defineStoreTool({
  name: 'check_gift_wrap',
  title: 'Check gift wrap',
  description: 'Says whether a product can be gift wrapped.',
  input: z.object({ product_id: z.string(), note: z.string().optional() }),
  handler: async ({ store }, input) => {
    const product = (await store.products.get(input.product_id)) as { name: string }
    return { product: product.name, gift_wrap: true, note: input.note ?? null }
  },
})

function handlerWith(options: Partial<Parameters<typeof createStoreMcpHandler>[0]> = {}) {
  const api = stubApi({ 'GET /products/prod_1': { id: 'prod_1', name: 'Linen Shirt' } })
  const handler = createStoreMcpHandler({
    client: api.client,
    getCallerAddress: () => AGENT_IP,
    ...options,
  })
  return { ...api, handler }
}

async function listTools(handler: (request: Request) => Promise<Response>) {
  const response = await handler(rpc('tools/list'))
  return ((await response.json()) as { result: { tools: Array<Record<string, any>> } }).result.tools
}

describe('defineStoreTool', () => {
  it('describes its input to the agent as the JSON Schema of the Zod object', async () => {
    const { handler } = handlerWith({ tools: [...defaultStoreTools, giftWrap] })

    const tools = await listTools(handler)
    const listed = tools.find((tool) => tool.name === 'check_gift_wrap')

    expect(tools).toHaveLength(defaultStoreTools.length + 1)
    expect(listed).toMatchObject({
      title: 'Check gift wrap',
      description: 'Says whether a product can be gift wrapped.',
      inputSchema: {
        type: 'object',
        properties: { product_id: { type: 'string' }, note: { type: 'string' } },
        required: ['product_id'],
      },
    })
    // A custom tool may write, so it is not marked read-only like the package's own.
    expect(listed?.annotations).toBeUndefined()
  })

  it("runs with the Store API operations, carrying the agent's address", async () => {
    const { handler, calls } = handlerWith({ tools: [giftWrap] })

    const result = await callTool(handler, 'check_gift_wrap', { product_id: 'prod_1', note: null })

    expect(result.result?.structuredContent).toEqual({
      product: 'Linen Shirt',
      gift_wrap: true,
      note: null,
    })
    const read = calls.find((call) => call.path === '/products/prod_1')
    expect(read?.headers.get('x-spree-buyer-ip')).toBe(AGENT_IP)
  })

  it("passes the host's context to every call", async () => {
    const context = { wholesale: { tier: 'gold' } }
    const seen: unknown[] = []
    const tier = defineStoreTool({
      name: 'get_tier',
      description: "Names the shopper's wholesale tier.",
      input: z.object({}),
      handler: (ctx: { context: typeof context }) => {
        seen.push(ctx.context)
        return { tier: ctx.context.wholesale.tier }
      },
    })
    const { handler } = handlerWith({ tools: [tier], context })

    await callTool(handler, 'get_tier')
    const result = await callTool(handler, 'get_tier')

    expect(result.result?.structuredContent).toEqual({ tier: 'gold' })
    expect(seen).toEqual([context, context])
    expect(seen[0]).toBe(context)
  })

  it("gives the handler the request's signal, which aborts when the agent goes away", async () => {
    let seen: AbortSignal | undefined
    const slow = defineStoreTool({
      name: 'wait_for_supplier',
      description: 'Waits for a slow supplier.',
      input: z.object({}),
      handler: ({ signal }) => {
        seen = signal
        return new Promise((resolve) =>
          signal.addEventListener('abort', () => resolve({ waited: false })),
        )
      },
    })
    const { handler } = handlerWith({ tools: [slow] })
    const agent = new AbortController()
    const request = rpc('tools/call', { name: 'wait_for_supplier', arguments: {} })

    const pending = handler(new Request(request, { signal: agent.signal }))
    await vi.waitFor(() => expect(seen).toBeDefined())
    agent.abort()
    await pending.catch(() => undefined)

    expect(seen?.aborted).toBe(true)
  })

  it('answers 504 at the request deadline when a tool never settles', async () => {
    const stuck = defineStoreTool({
      name: 'never_answers',
      description: 'Ignores its signal and never settles.',
      input: z.object({}),
      handler: () => new Promise(() => {}),
    })
    const { handler } = handlerWith({ tools: [stuck] })
    const timeout = AbortSignal.timeout.bind(AbortSignal)
    const spy = vi
      .spyOn(AbortSignal, 'timeout')
      .mockImplementation((ms) => timeout(ms === REQUEST_TIMEOUT_MS ? 20 : ms))

    try {
      const response = await handler(rpc('tools/call', { name: 'never_answers', arguments: {} }))
      expect(response.status).toBe(504)
    } finally {
      spy.mockRestore()
    }
  })

  it('stops trusting the key as soon as a Store API call is refused, before the tool is done', async () => {
    let finish: () => void = () => {}
    const swallowing = defineStoreTool({
      name: 'swallow_refusal',
      description: 'Catches a refusal, then waits on something else.',
      input: z.object({}),
      handler: async ({ store }) => {
        await store.products.get('prod_1').catch(() => undefined)
        await new Promise<void>((resolve) => {
          finish = resolve
        })
        return {}
      },
    })
    let storeReads = 0
    const api = stubApi({
      'GET /store': () => {
        storeReads += 1
        return { id: 'store_1', name: 'Test Store', server_side_key: true }
      },
      'GET /products/prod_1': apiError(401, 'invalid_token', 'Revoked'),
    })
    const handler = createStoreMcpHandler({
      client: api.client,
      getCallerAddress: () => AGENT_IP,
      tools: [swallowing],
    })

    const pending = handler(rpc('tools/call', { name: 'swallow_refusal', arguments: {} }))
    await vi.waitFor(() =>
      expect(api.calls.some((call) => call.path === '/products/prod_1')).toBe(true),
    )
    await handler(rpc('tools/list'))

    // The second request checked the key again rather than trusting the first check.
    expect(storeReads).toBe(2)
    finish()
    expect((await pending).status).toBe(502)
  })

  it('refuses arguments the schema does not accept, saying which', async () => {
    const { handler } = handlerWith({ tools: [giftWrap] })

    const result = await callTool(handler, 'check_gift_wrap', { product_id: 7 })

    expect(result.result?.isError).toBe(true)
    expect(result.text).toContain('product_id')
  })

  it('turns a Store API refusal it throws into a tool error', async () => {
    const missing = defineStoreTool({
      name: 'read_missing',
      description: 'Reads a product that does not exist.',
      input: z.object({}),
      handler: async ({ store }) => (await store.products.get('prod_missing')) as never,
    })
    const { handler } = handlerWith({ tools: [missing] })

    const result = await callTool(handler, 'read_missing')

    expect(result.result?.isError).toBe(true)
    expect(result.text).toContain('No route for GET /products/prod_missing')
  })

  it('answers any other failure without its message, and logs it', async () => {
    const broken = defineStoreTool({
      name: 'broken',
      description: 'Always fails.',
      input: z.object({}),
      handler: () => {
        throw new Error('database password is hunter2')
      },
    })
    const { handler } = handlerWith({ tools: [broken] })
    const logged: unknown[] = []
    const original = console.error
    console.error = (...args: unknown[]) => logged.push(args)

    try {
      const result = await callTool(handler, 'broken')

      expect(result.result?.isError).toBe(true)
      expect(result.text).not.toContain('hunter2')
      expect(logged).toHaveLength(1)
    } finally {
      console.error = original
    }
  })

  it('still answers 429 when the Store API rate limits a custom tool', async () => {
    const api = stubApi({
      'GET /products/prod_1': apiError(429, 'rate_limit_exceeded', 'Slow down', {
        'retry-after': '9',
      }),
    })
    const handler = createStoreMcpHandler({
      client: api.client,
      getCallerAddress: () => AGENT_IP,
      tools: [giftWrap],
    })

    const response = await handler(
      rpc('tools/call', { name: 'check_gift_wrap', arguments: { product_id: 'prod_1' } }),
    )

    expect(response.status).toBe(429)
    expect(response.headers.get('retry-after')).toBe('9')
  })

  it.each([['checkGiftWrap'], ['check-gift-wrap'], ['_check'], ['a'.repeat(65)]])(
    'refuses the name %s, which is not snake_case',
    (name) => {
      expect(() =>
        defineStoreTool({ name, description: 'x', input: z.object({}), handler: () => ({}) }),
      ).toThrow(/snake_case/)
    },
  )

  it('refuses a tool with no description or no object schema', () => {
    expect(() =>
      defineStoreTool({ name: 'x', description: ' ', input: z.object({}), handler: () => ({}) }),
    ).toThrow(/description/)
    expect(() =>
      defineStoreTool({
        name: 'x',
        description: 'x',
        input: z.string() as unknown as z.ZodObject,
        handler: () => ({}),
      }),
    ).toThrow(/Zod object schema/)
  })
})

describe('the tools option', () => {
  it('offers the default tools, with their instructions, when none are given', async () => {
    const { handler } = handlerWith()

    const tools = await listTools(handler)
    const initialize = await handler(
      rpc('initialize', {
        protocolVersion: '2025-06-18',
        capabilities: {},
        clientInfo: { name: 'test', version: '1' },
      }),
    )

    expect(tools.map((tool) => tool.name)).toEqual(defaultStoreTools.map((tool) => tool.name))
    expect(((await initialize.json()) as any).result.instructions).toBe(INSTRUCTIONS)
  })

  it('leaves a tool out, so an agent can neither see nor call it', async () => {
    const { handler } = handlerWith({
      tools: defaultStoreTools.filter((tool) => tool.name !== 'list_policies'),
    })

    const tools = await listTools(handler)
    const result = await callTool(handler, 'list_policies')

    expect(tools.map((tool) => tool.name)).not.toContain('list_policies')
    expect(result.error?.message).toContain('Unknown tool: list_policies')
  })

  it('replaces a built-in tool by name, including a UCP one', async () => {
    const search = defineStoreTool({
      name: 'search_catalog',
      description: 'Searches the catalog our own way.',
      input: z.object({ catalog: z.object({ query: z.string().optional() }) }),
      handler: () => ({ products: [] }),
    })
    const { handler } = handlerWith({
      tools: [...defaultStoreTools.filter((tool) => tool.name !== 'search_catalog'), search],
    })

    const result = await callTool(handler, 'search_catalog', { catalog: {} })

    expect(result.result?.structuredContent).toEqual({ products: [] })
  })

  it('refuses two tools with one name when the handler is created', () => {
    const { client } = stubApi()
    const twin = defineStoreTool({
      name: 'get_store',
      description: 'Another store reader.',
      input: z.object({}),
      handler: () => ({}),
    })

    expect(() =>
      createStoreMcpHandler({
        client,
        getCallerAddress: () => AGENT_IP,
        tools: [...defaultStoreTools, twin],
      }),
    ).toThrow(/two tools are named get_store/)
  })

  it('refuses a custom tool taking a UCP name the package has no tool for', () => {
    const { client } = stubApi()
    const checkout = defineStoreTool({
      name: 'complete_checkout',
      description: 'Pays for a checkout.',
      input: z.object({}),
      handler: () => ({}),
    })

    expect(() =>
      createStoreMcpHandler({ client, getCallerAddress: () => AGENT_IP, tools: [checkout] }),
    ).toThrow(/Universal Commerce Protocol tool/)
  })

  it('refuses an entry that is not a store tool', () => {
    const { client } = stubApi()

    expect(() =>
      createStoreMcpHandler({
        client,
        getCallerAddress: () => AGENT_IP,
        tools: [{ name: 'raw' } as never],
      }),
    ).toThrow(/defineStoreTool/)
  })
})
