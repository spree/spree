import { createClient, SpreeError } from '@spree/sdk'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { buildUcpProfile, serveUcpProfile, UCP_VERSION } from '../src/store'
import { forgetProfile } from '../src/store/profile'
import { major, minor } from '../src/store/ucp'
import { apiError, HANDLER, OFFERED_HANDLER, STORE_RECORD, stubApi } from './support'

describe('buildUcpProfile', () => {
  it("names the storefront's /mcp as the endpoint", async () => {
    const { client } = stubApi({
      'GET /store': { ...STORE_RECORD, storefront_url: 'https://shop.example.test/' },
    })

    expect(await buildUcpProfile({ client })).toEqual({
      ucp: {
        version: '2026-08-25',
        services: {
          'dev.ucp.shopping': [
            {
              version: '2026-08-25',
              spec: 'https://ucp.dev/2026-08-25/specification/overview/',
              transport: 'mcp',
              endpoint: 'https://shop.example.test/mcp',
              schema: 'https://ucp.dev/2026-08-25/services/shopping/mcp.openrpc.json',
            },
          ],
        },
        capabilities: {
          'dev.ucp.shopping.catalog.search': [
            {
              version: '2026-08-25',
              spec: 'https://ucp.dev/2026-08-25/specification/shopping/catalog/search',
              schema: 'https://ucp.dev/2026-08-25/schemas/shopping/catalog_search.json',
            },
          ],
          'dev.ucp.shopping.catalog.lookup': [
            {
              version: '2026-08-25',
              spec: 'https://ucp.dev/2026-08-25/specification/shopping/catalog/lookup',
              schema: 'https://ucp.dev/2026-08-25/schemas/shopping/catalog_lookup.json',
            },
          ],
          'dev.ucp.shopping.cart': [
            {
              version: '2026-08-25',
              spec: 'https://ucp.dev/2026-08-25/specification/shopping/cart',
              schema: 'https://ucp.dev/2026-08-25/schemas/shopping/cart.json',
            },
          ],
          'dev.ucp.shopping.checkout': [
            {
              version: '2026-08-25',
              spec: 'https://ucp.dev/2026-08-25/specification/shopping/checkout',
              schema: 'https://ucp.dev/2026-08-25/schemas/shopping/checkout.json',
            },
          ],
          'dev.ucp.shopping.discount': [
            {
              version: '2026-08-25',
              spec: 'https://ucp.dev/2026-08-25/specification/shopping/extensions/discount',
              schema: 'https://ucp.dev/2026-08-25/schemas/shopping/discount.json',
              extends: ['dev.ucp.shopping.cart', 'dev.ucp.shopping.checkout'],
            },
          ],
          'dev.ucp.shopping.fulfillment': [
            {
              version: '2026-08-25',
              spec: 'https://ucp.dev/2026-08-25/specification/shopping/extensions/fulfillment',
              schema: 'https://ucp.dev/2026-08-25/schemas/shopping/fulfillment.json',
              extends: ['dev.ucp.shopping.checkout'],
            },
          ],
          'dev.ucp.shopping.order': [
            {
              version: '2026-08-25',
              spec: 'https://ucp.dev/2026-08-25/specification/shopping/order',
              schema: 'https://ucp.dev/2026-08-25/schemas/shopping/order.json',
            },
          ],
        },
        payment_handlers: {},
      },
    })
    expect(UCP_VERSION).toBe('2026-08-25')
  })

  it("publishes the store's public signing key, and none for a store that cannot sign", async () => {
    const key = { kty: 'EC', crv: 'P-256', x: 'x', y: 'y', kid: 'k', use: 'sig', alg: 'ES256' }
    const store = { ...STORE_RECORD, storefront_url: 'https://shop.example.test' }
    const signing = stubApi({ 'GET /store': { ...store, signing_jwk: key } })
    const unable = stubApi({ 'GET /store': { ...store, signing_jwk: null } })

    expect((await buildUcpProfile({ client: signing.client }))?.keys).toEqual([key])
    expect(await buildUcpProfile({ client: unable.client })).not.toHaveProperty('keys')
  })

  it('lists the handlers agents can pay with, as their provider declares them', async () => {
    const { client } = stubApi({
      'GET /store': { ...STORE_RECORD, storefront_url: 'https://shop.example.test' },
      'GET /agent_payment_methods': {
        data: [{ id: 'pm_1', agent_payment_handlers: [HANDLER] }],
      },
    })

    expect((await buildUcpProfile({ client }))?.ucp.payment_handlers).toEqual({
      'com.example.payments': [OFFERED_HANDLER],
    })
  })

  it('keeps the built profile for a short time', async () => {
    const { client, calls } = stubApi({
      'GET /store': { ...STORE_RECORD, storefront_url: 'https://shop.example.test' },
    })

    await buildUcpProfile({ client })
    await buildUcpProfile({ client })

    expect(calls.map((call) => call.path)).toEqual(['/store', '/agent_payment_methods'])
  })

  it('shares one read between requests at the same moment', async () => {
    const { client, calls } = stubApi({
      'GET /store': { ...STORE_RECORD, storefront_url: 'https://shop.example.test' },
    })
    await Promise.all([buildUcpProfile({ client }), buildUcpProfile({ client })])

    expect(calls.filter((call) => call.path === '/store')).toHaveLength(1)
  })

  it('does not keep a read that was dropped while it was in flight', async () => {
    let answer: () => void = () => {}
    const { client, calls } = stubApi({
      'GET /store': () =>
        new Promise((resolve) => {
          answer = () => resolve({ ...STORE_RECORD, storefront_url: 'https://s.test' })
        }),
    })
    const first = buildUcpProfile({ client })
    await vi.waitFor(() => expect(calls).toHaveLength(1))
    forgetProfile(client)
    answer()
    await first

    const second = buildUcpProfile({ client })
    await vi.waitFor(() => expect(calls.filter((call) => call.path === '/store')).toHaveLength(2))
    answer()
    await second
  })

  it('reads again after a failed read', async () => {
    let fail = true
    const { client } = stubApi({
      'GET /store': () =>
        fail
          ? apiError(500, 'internal', 'Down')
          : { ...STORE_RECORD, storefront_url: 'https://s.test' },
    })
    await expect(buildUcpProfile({ client })).rejects.toBeInstanceOf(SpreeError)
    fail = false

    expect(await buildUcpProfile({ client })).not.toBeNull()
  })

  it('names the SDK version it needs when the client cannot say whether it retries', () => {
    const client = { store: { get: async () => STORE_RECORD } } as unknown as Parameters<
      typeof buildUcpProfile
    >[0]['client']

    expect(() => buildUcpProfile({ client })).toThrow(/@spree\/sdk 6.2 or later/)
  })

  it('refuses a client that retries', () => {
    const client = createClient({ baseUrl: 'https://api.test', publishableKey: 'pk_test' })

    expect(() => buildUcpProfile({ client })).toThrow(/retry: false/)
  })

  it('answers null without a storefront URL', async () => {
    const { client } = stubApi({ 'GET /store': { ...STORE_RECORD, storefront_url: null } })

    expect(await buildUcpProfile({ client })).toBeNull()
  })

  it('answers null when the key is not server-side', async () => {
    const { client } = stubApi({
      'GET /store': {
        ...STORE_RECORD,
        storefront_url: 'https://shop.example.test',
        server_side_key: false,
      },
    })

    expect(await buildUcpProfile({ client })).toBeNull()
  })

  it('throws a Store API failure', async () => {
    const { client } = stubApi({ 'GET /store': apiError(401, 'invalid_token', 'Bad key') })

    await expect(buildUcpProfile({ client })).rejects.toBeInstanceOf(SpreeError)
  })
})

describe('serveUcpProfile', () => {
  afterEach(() => {
    vi.restoreAllMocks()
  })

  it('answers the profile', async () => {
    const { client } = stubApi({
      'GET /store': { ...STORE_RECORD, storefront_url: 'https://shop.example.test' },
    })
    const response = await serveUcpProfile({ client })

    expect(response.status).toBe(200)
    expect((await response.json()).ucp.version).toBe(UCP_VERSION)
  })

  it('answers 404 without a profile', async () => {
    const { client } = stubApi()

    expect((await serveUcpProfile({ client })).status).toBe(404)
  })

  it('passes a Store API 429 on with its Retry-After', async () => {
    const { client } = stubApi({
      'GET /store': apiError(429, 'rate_limit_exceeded', 'Slow down', { 'Retry-After': '20' }),
    })
    const response = await serveUcpProfile({ client })

    expect(response.status).toBe(429)
    expect(response.headers.get('retry-after')).toBe('20')
  })

  it('answers 502 when the Store API fails', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {})
    const { client } = stubApi({ 'GET /store': apiError(500, 'internal', 'Down') })

    expect((await serveUcpProfile({ client })).status).toBe(502)
  })
})

describe('amounts', () => {
  it('reads Store API amounts in minor units, never through a float', () => {
    expect(minor('19.99', 'USD')).toBe(1999)
    expect(minor('0.29', 'USD')).toBe(29)
    expect(minor('1500', 'JPY')).toBe(1500)
    expect(minor('1.234', 'KWD')).toBe(1234)
    expect(minor(null, 'USD')).toBeUndefined()
    expect(minor('abc', 'USD')).toBeUndefined()
  })

  it('reads amounts the agent sent in minor units as decimal strings', () => {
    expect(major(2500, 'USD')).toBe('25.00')
    expect(major('5', 'USD')).toBe('0.05')
    expect(major(1500, 'JPY')).toBe('1500')
    expect(major(-1, 'USD')).toBeUndefined()
    expect(major(25.5, 'USD')).toBeUndefined()
    expect(major('1'.repeat(16), 'USD')).toBeUndefined()
  })
})
