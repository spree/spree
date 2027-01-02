import { afterEach, describe, expect, it, vi } from 'vitest'
import { createClient } from '../src'
import { TEST_API_KEY, TEST_BASE_URL } from './helpers'

describe('createClient', () => {
  afterEach(() => vi.unstubAllGlobals())

  it('says whether it retries', () => {
    expect(
      createClient({ baseUrl: TEST_BASE_URL, publishableKey: TEST_API_KEY }).retryEnabled,
    ).toBe(true)
    expect(
      createClient({ baseUrl: TEST_BASE_URL, publishableKey: TEST_API_KEY, retry: false })
        .retryEnabled,
    ).toBe(false)
  })

  it('uses an explicit base URL when a native window has no location', async () => {
    vi.stubGlobal('window', {})
    const client = createClient({ baseUrl: TEST_BASE_URL, publishableKey: TEST_API_KEY })
    await expect(client.products.list()).resolves.toHaveProperty('data')
  })

  it('does not read browser location when an explicit base URL is configured', async () => {
    vi.stubGlobal('window', {
      get location() {
        throw new Error('location is unavailable')
      },
    })
    const client = createClient({ baseUrl: TEST_BASE_URL, publishableKey: TEST_API_KEY })
    await expect(client.products.list()).resolves.toHaveProperty('data')
  })

  it('resolves an empty base URL against the browser origin', async () => {
    vi.stubGlobal('window', { location: { origin: TEST_BASE_URL } })
    const client = createClient({ baseUrl: '', publishableKey: TEST_API_KEY })
    await expect(client.products.list()).resolves.toHaveProperty('data')
  })

  it('reports a missing base URL when a native window has no location', async () => {
    vi.stubGlobal('window', {})
    const client = createClient({ baseUrl: '', publishableKey: TEST_API_KEY })
    const request = client.products.list()
    await expect(request).rejects.toBeInstanceOf(TypeError)
    await expect(request).rejects.toThrow('baseUrl is required in non-browser environments')
  })

  it('creates a client via factory function', () => {
    const client = createClient({
      baseUrl: TEST_BASE_URL,
      publishableKey: TEST_API_KEY,
    })
    expect(client).toBeDefined()
    expect(client.products).toBeDefined()
  })

  it('strips trailing slash from baseUrl', async () => {
    const client = createClient({
      baseUrl: `${TEST_BASE_URL}/`,
      publishableKey: TEST_API_KEY,
    })
    const result = await client.products.list()
    expect(result.data).toBeDefined()
  })

  it('accepts a custom fetch implementation', async () => {
    let capturedUrl = ''
    const customFetch = async (input: string | URL | Request, _init?: RequestInit) => {
      capturedUrl = input.toString()
      return new Response(
        JSON.stringify({
          data: [],
          meta: {
            page: 1,
            limit: 25,
            count: 0,
            pages: 0,
            from: 0,
            to: 0,
            in: 0,
            previous: null,
            next: null,
          },
        }),
        {
          status: 200,
          headers: { 'Content-Type': 'application/json' },
        },
      )
    }

    const client = createClient({
      baseUrl: TEST_BASE_URL,
      publishableKey: TEST_API_KEY,
      fetch: customFetch,
    })

    await client.products.list()
    expect(capturedUrl).toContain('/api/v3/store/products')
  })

  it('sends x-spree-api-key header on every request', async () => {
    let capturedHeaders: Record<string, string> = {}
    const customFetch = async (_input: string | URL | Request, init?: RequestInit) => {
      capturedHeaders = Object.fromEntries(
        Object.entries((init?.headers as Record<string, string>) || {}),
      )
      return new Response(
        JSON.stringify({
          data: [],
          meta: {
            page: 1,
            limit: 25,
            count: 0,
            pages: 0,
            from: 0,
            to: 0,
            in: 0,
            previous: null,
            next: null,
          },
        }),
        {
          status: 200,
          headers: { 'Content-Type': 'application/json' },
        },
      )
    }

    const client = createClient({
      baseUrl: TEST_BASE_URL,
      publishableKey: 'my-secret-key',
      fetch: customFetch,
    })

    await client.products.list()
    expect(capturedHeaders['x-spree-api-key']).toBe('my-secret-key')
  })

  it('sends Authorization header when token is provided', async () => {
    let capturedHeaders: Record<string, string> = {}
    const customFetch = async (_input: string | URL | Request, init?: RequestInit) => {
      capturedHeaders = Object.fromEntries(
        Object.entries((init?.headers as Record<string, string>) || {}),
      )
      return new Response(
        JSON.stringify({
          data: [],
          meta: {
            page: 1,
            limit: 25,
            count: 0,
            pages: 0,
            from: 0,
            to: 0,
            in: 0,
            previous: null,
            next: null,
          },
        }),
        {
          status: 200,
          headers: { 'Content-Type': 'application/json' },
        },
      )
    }

    const client = createClient({
      baseUrl: TEST_BASE_URL,
      publishableKey: TEST_API_KEY,
      fetch: customFetch,
    })

    await client.products.list({}, { token: 'my-jwt-token' })
    expect(capturedHeaders.Authorization).toBe('Bearer my-jwt-token')
  })

  it('sends locale and currency headers when provided', async () => {
    let capturedHeaders: Record<string, string> = {}
    const customFetch = async (_input: string | URL | Request, init?: RequestInit) => {
      capturedHeaders = Object.fromEntries(
        Object.entries((init?.headers as Record<string, string>) || {}),
      )
      return new Response(
        JSON.stringify({
          data: [],
          meta: {
            page: 1,
            limit: 25,
            count: 0,
            pages: 0,
            from: 0,
            to: 0,
            in: 0,
            previous: null,
            next: null,
          },
        }),
        {
          status: 200,
          headers: { 'Content-Type': 'application/json' },
        },
      )
    }

    const client = createClient({
      baseUrl: TEST_BASE_URL,
      publishableKey: TEST_API_KEY,
      fetch: customFetch,
    })

    await client.products.list({}, { locale: 'fr', currency: 'EUR', channel: 'pos' })
    expect(capturedHeaders['x-spree-locale']).toBe('fr')
    expect(capturedHeaders['x-spree-currency']).toBe('EUR')
    expect(capturedHeaders['x-spree-channel']).toBe('pos')
  })

  it('sends the buyer IP header when provided', async () => {
    let capturedHeaders: Record<string, string> = {}
    const customFetch = async (_input: string | URL | Request, init?: RequestInit) => {
      capturedHeaders = Object.fromEntries(
        Object.entries((init?.headers as Record<string, string>) || {}),
      )
      return new Response(JSON.stringify({ data: [], meta: {} }), {
        status: 200,
        headers: { 'Content-Type': 'application/json' },
      })
    }

    const client = createClient({
      baseUrl: TEST_BASE_URL,
      publishableKey: TEST_API_KEY,
      fetch: customFetch,
    })

    await client.products.list()
    expect(capturedHeaders).not.toHaveProperty('x-spree-buyer-ip')

    await client.products.list({}, { buyerIp: '203.0.113.7' })
    expect(capturedHeaders['x-spree-buyer-ip']).toBe('203.0.113.7')

    await client.auth.login({ email: 'a@example.com', password: 'x' }, { buyerIp: '198.51.100.1' })
    expect(capturedHeaders['x-spree-buyer-ip']).toBe('198.51.100.1')

    await client.request('GET', '/brands', {
      buyerIp: '192.0.2.4',
      headers: { 'X-Spree-Buyer-IP': '10.0.0.1', 'x-custom': 'kept' },
    })
    expect(capturedHeaders['x-spree-buyer-ip']).toBe('192.0.2.4')
    expect(capturedHeaders).not.toHaveProperty('X-Spree-Buyer-IP')
    expect(capturedHeaders['x-custom']).toBe('kept')
  })

  it('uses client-level channel default when no per-request override', async () => {
    let capturedHeaders: Record<string, string> = {}
    const customFetch = async (_input: string | URL | Request, init?: RequestInit) => {
      capturedHeaders = Object.fromEntries(
        Object.entries((init?.headers as Record<string, string>) || {}),
      )
      return new Response(
        JSON.stringify({
          data: [],
          meta: {
            page: 1,
            limit: 25,
            count: 0,
            pages: 0,
            from: 0,
            to: 0,
            in: 0,
            previous: null,
            next: null,
          },
        }),
        {
          status: 200,
          headers: { 'Content-Type': 'application/json' },
        },
      )
    }

    const client = createClient({
      baseUrl: TEST_BASE_URL,
      publishableKey: TEST_API_KEY,
      channel: 'wholesale',
      fetch: customFetch,
    })

    await client.products.list()
    expect(capturedHeaders['x-spree-channel']).toBe('wholesale')

    // Per-request override wins over the client default
    await client.products.list({}, { channel: 'pos' })
    expect(capturedHeaders['x-spree-channel']).toBe('pos')
  })

  it('exposes all resource namespaces directly', () => {
    const client = createClient({
      baseUrl: TEST_BASE_URL,
      publishableKey: TEST_API_KEY,
    })

    expect(client.auth).toBeDefined()
    expect(client.products).toBeDefined()
    expect(client.categories).toBeDefined()
    expect(client.countries).toBeDefined()
    expect(client.currencies).toBeDefined()
    expect(client.locales).toBeDefined()
    expect(client.carts).toBeDefined()
    expect(client.orders).toBeDefined()
    expect(client.customer).toBeDefined()
    expect(client.wishlists).toBeDefined()
  })

  it('supports setLocale, setCurrency, setCountry, setChannel', () => {
    const client = createClient({
      baseUrl: TEST_BASE_URL,
      publishableKey: TEST_API_KEY,
    })

    expect(() => {
      client.setLocale('fr')
      client.setCurrency('EUR')
      client.setCountry('FR')
      client.setChannel('pos')
    }).not.toThrow()
  })

  it('setChannel updates the channel applied to subsequent requests', async () => {
    let capturedHeaders: Record<string, string> = {}
    const customFetch = async (_input: string | URL | Request, init?: RequestInit) => {
      capturedHeaders = Object.fromEntries(
        Object.entries((init?.headers as Record<string, string>) || {}),
      )
      return new Response(
        JSON.stringify({
          data: [],
          meta: {
            page: 1,
            limit: 25,
            count: 0,
            pages: 0,
            from: 0,
            to: 0,
            in: 0,
            previous: null,
            next: null,
          },
        }),
        {
          status: 200,
          headers: { 'Content-Type': 'application/json' },
        },
      )
    }

    const client = createClient({
      baseUrl: TEST_BASE_URL,
      publishableKey: TEST_API_KEY,
      fetch: customFetch,
    })

    await client.products.list()
    expect(capturedHeaders['x-spree-channel']).toBeUndefined()

    client.setChannel('pos')
    await client.products.list()
    expect(capturedHeaders['x-spree-channel']).toBe('pos')

    client.setChannel('wholesale')
    await client.products.list()
    expect(capturedHeaders['x-spree-channel']).toBe('wholesale')
  })

  it('names the company a customer buys for, per request or on the client', async () => {
    const sent: (string | undefined)[] = []
    const client = createClient({
      baseUrl: TEST_BASE_URL,
      publishableKey: TEST_API_KEY,
      fetch: async (_input, init) => {
        sent.push(new Headers(init?.headers).get('x-spree-company') ?? undefined)
        return Response.json({ data: [], meta: {} })
      },
    })

    await client.products.list()
    await client.products.list({}, { company: 'comp_1' })
    client.setCompany('comp_2')
    await client.products.list()
    await client.products.list({}, { company: 'comp_1' })
    // Not joined with a header of the caller's own in another case.
    await client.products.list({}, { headers: { 'X-Spree-Company': 'comp_1' } })
    client.setCompany(undefined)
    await client.products.list()

    expect(sent).toEqual([undefined, 'comp_1', 'comp_2', 'comp_1', 'comp_2', undefined])
  })
})
