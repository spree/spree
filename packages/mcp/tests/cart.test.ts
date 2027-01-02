import { describe, expect, it, vi } from 'vitest'
import { ANSWER_RESERVE_MS, REQUEST_TIMEOUT_MS } from '../src/store/handler'
import { agentProfile, cartId, parseCartId } from '../src/store/ucp'
import { apiError, type Call, callTool, handlerFor, page, STORE_RECORD, stubApi } from './support'

const TOKEN = 'secretToken123'
const ID = `cart_abc.${TOKEN}`
const STORE = { ...STORE_RECORD, storefront_url: 'https://shop.example.test' }
const checkoutPath = ({ id, token }: { id: string; token: string }) =>
  `/cart/resume?${new URLSearchParams({ id, token })}`
const orderPath = ({ id, token }: { id: string; token: string }) =>
  `/orders/view?${new URLSearchParams({ id, token })}`
const ORDER_LINK = `https://shop.example.test/orders/view?id=cart_abc&token=${TOKEN}`
const LINK = `https://shop.example.test/cart/resume?id=cart_abc&token=${TOKEN}`
const LINES = [{ item: { id: 'variant_1' }, quantity: 2 }]
const CANCEL_META = { 'idempotency-key': 'key-1' }

function lineJson(id: string, overrides: Record<string, unknown> = {}) {
  return {
    id,
    variant_id: 'variant_1',
    quantity: 2,
    name: 'Linen Shirt',
    options_text: 'Color: Blue',
    price: '25.00',
    total: '45.00',
    thumbnail_url: 'https://cdn.example.test/shirt.jpg',
    ...overrides,
  }
}

function cartJson(overrides: Record<string, unknown> = {}) {
  return {
    id: 'cart_abc',
    token: TOKEN,
    email: 'buyer@example.test',
    currency: 'USD',
    item_total: '50.00',
    discount_total: '-5.00',
    delivery_total: '0.0',
    additional_tax_total: '3.60',
    included_tax_total: '1.00',
    fee_total: '1.40',
    total: '50.00',
    warnings: [],
    items: [lineJson('li_1')],
    ...overrides,
  }
}

function orderJson(overrides: Record<string, unknown> = {}) {
  return {
    ...cartJson(),
    id: 'or_1',
    number: 'R1001',
    completed_at: '2026-12-20T10:00:00Z',
    fulfillment_status: 'partial',
    manual_discounts: [],
    shipping_address: { first_name: 'Ada', address1: '1 Secret Street', phone: '555' },
    fulfillments: [],
    ...overrides,
  }
}

const missing = apiError.bind(null, 404, 'record_not_found', 'Cart not found')

function setup(
  routes: Record<string, unknown> = {},
  options: Parameters<typeof handlerFor>[1] = { checkoutPath, orderPath },
) {
  const api = stubApi({ 'GET /store': STORE, ...routes })
  const handler = handlerFor(api.client, options)
  return {
    ...api,
    call: async (name: string, args: Record<string, unknown>, headers: HeadersInit = {}) => {
      const response = await callTool(handler, name, args, headers)
      expect(response.status).toBe(200)
      expect(response.error).toBeUndefined()
      return response.result?.structuredContent as Record<string, any>
    },
    /** What the tools asked the Store API, without the handler's own read of the store. */
    asked: () => api.calls.filter((call) => call.path !== '/store'),
  }
}

describe('create_cart', () => {
  it('creates the cart and answers a UCP cart in minor units', async () => {
    const { call, asked } = setup({ 'POST /carts': cartJson() })

    const cart = await call('create_cart', {
      cart: { line_items: LINES, context: { address_country: 'US', language: 'en' } },
    })

    expect(cart).toEqual({
      ucp: {
        version: '2026-08-25',
        status: 'success',
        capabilities: {
          'dev.ucp.shopping.cart': [{ version: '2026-08-25' }],
          'dev.ucp.shopping.discount': [{ version: '2026-08-25' }],
        },
      },
      id: ID,
      line_items: [
        {
          id: 'li_1',
          item: {
            id: 'variant_1',
            title: 'Linen Shirt — Color: Blue',
            price: 2500,
            image_url: 'https://cdn.example.test/shirt.jpg',
          },
          quantity: 2,
          totals: [
            { type: 'subtotal', amount: 5000 },
            { type: 'total', amount: 4500 },
          ],
        },
      ],
      currency: 'USD',
      totals: [
        { type: 'subtotal', amount: 5000 },
        { type: 'discount', amount: -500 },
        { type: 'tax', amount: 360 },
        { type: 'fee', amount: 140 },
        { type: 'total', amount: 5000 },
      ],
      buyer: { email: 'buyer@example.test' },
      continue_url: LINK,
    })
    expect(asked()).toHaveLength(1)
    expect(asked()[0].body).toEqual({ items: [{ variant_id: 'variant_1', quantity: 2 }] })
    expect(asked()[0].headers.get('x-spree-country')).toBe('US')
    expect(asked()[0].headers.get('x-spree-locale')).toBe('en')
  })

  it('converts money in a currency with no minor unit, and an amount past what a float holds', async () => {
    const { call } = setup({
      'POST /carts': cartJson({
        currency: 'JPY',
        item_total: '2500.0',
        total: '9007199254740991.0',
        items: [lineJson('li_1', { price: '1250.0', total: '2500.0' })],
      }),
    })
    const cart = await call('create_cart', { cart: { line_items: LINES } })

    expect(cart.line_items[0].item.price).toBe(1250)
    expect(cart.totals[0]).toEqual({ type: 'subtotal', amount: 2500 })
    expect(cart.totals.at(-1)).toEqual({ type: 'total', amount: Number.MAX_SAFE_INTEGER })
  })

  it('multiplies a unit price before it rounds it', async () => {
    const { call } = setup({
      'POST /carts': cartJson({ items: [lineJson('li_1', { price: '0.1250', quantity: 4 })] }),
    })
    const cart = await call('create_cart', { cart: { line_items: LINES } })

    expect(cart.line_items[0].totals[0]).toEqual({ type: 'subtotal', amount: 50 })
  })

  it("prices the cart in the market's currency, whatever the client's own default is", async () => {
    const { client, calls } = stubApi({ 'GET /store': STORE, 'POST /carts': cartJson() })
    client.setCurrency('GBP')
    await callTool(handlerFor(client), 'create_cart', {
      cart: { line_items: LINES, context: { address_country: 'DE' } },
    })

    const create = calls.find((call) => call.method === 'POST')
    expect(create?.headers.get('x-spree-country')).toBe('DE')
    expect(create?.headers.has('x-spree-currency')).toBe(false)
  })

  it('adds up two entries for one variant, which the cart keeps on one line', async () => {
    const { call, asked } = setup({ 'POST /carts': cartJson() })
    await call('create_cart', {
      cart: { line_items: [...LINES, { item: { id: 'variant_1' }, quantity: 3 }] },
    })

    expect(asked()[0].body.items).toEqual([{ variant_id: 'variant_1', quantity: 5 }])
  })

  it('passes on what the store changed, naming the line', async () => {
    const { call } = setup({
      'POST /carts': cartJson({
        warnings: [
          { code: 'low', message: 'Only 2 left', line_item_id: 'li_1' },
          { code: 'gone', message: 'Sold out', variant_id: 'variant_9', item_index: 1 },
        ],
      }),
    })
    const cart = await call('create_cart', { cart: { line_items: LINES } })

    expect(cart.messages).toEqual([
      { type: 'warning', code: 'low', content: 'Only 2 left', path: '$.line_items[0]' },
      { type: 'warning', code: 'gone', content: 'Sold out' },
    ])
  })

  it.each<[name: string, payload: unknown, code: string, path: string]>([
    ['a cart that is no object', 'shirt', 'invalid', '$.cart'],
    ['no line_items', { items: LINES }, 'invalid', '$.line_items'],
    [
      'an item sent as a bare id',
      { line_items: [{ item: 'variant_1' }] },
      'invalid_item',
      '$.line_items[0].item',
    ],
    [
      'a product id',
      { line_items: [...LINES, { item: { id: 'prod_1' }, quantity: 1 }] },
      'invalid_item',
      '$.line_items[1].item.id',
    ],
    ...[0, -1, 1.5, '2', 2_147_483_648].map((quantity): [string, unknown, string, string] => [
      `a quantity of ${JSON.stringify(quantity)}`,
      { line_items: [{ item: { id: 'variant_1' }, quantity }] },
      'invalid_quantity',
      '$.line_items[0].quantity',
    ]),
  ])('refuses %s without calling the store', async (_, payload, code, path) => {
    const { client, calls } = stubApi({ 'GET /store': STORE })
    const response = await callTool(handlerFor(client), 'create_cart', { cart: payload })

    if (typeof payload === 'string') {
      expect(response.text).toContain('cart must be an object')
    } else {
      expect(response.result?.isError).toBe(false)
      expect(response.result?.structuredContent).toMatchObject({
        ucp: { status: 'error' },
        messages: [{ type: 'error', code, path, severity: 'recoverable' }],
      })
    }
    expect(calls.filter((call) => call.path !== '/store')).toHaveLength(0)
  })

  it('names a variant the store does not sell as an unavailable item', async () => {
    const { call } = setup({
      'POST /carts': apiError(404, 'variant_not_found', 'Variant not found'),
    })
    const answer = await call('create_cart', { cart: { line_items: LINES } })

    expect(answer.messages).toEqual([
      expect.objectContaining({
        code: 'item_unavailable',
        severity: 'recoverable',
        path: '$.line_items',
      }),
    ])
  })

  it("answers any other refusal in the store's words", async () => {
    const { call } = setup({ 'POST /carts': apiError(422, 'validation_error', 'No can do') })
    const answer = await call('create_cart', { cart: { line_items: LINES } })

    expect(answer.ucp.status).toBe('error')
    expect(answer.messages[0]).toMatchObject({ code: 'validation_error', content: 'No can do' })
  })

  it('saves the email and the codes, and says what a cart cannot hold', async () => {
    const { call, asked } = setup({
      'POST /carts': cartJson(),
      'PATCH /carts/cart_abc': cartJson(),
    })
    const cart = await call('create_cart', {
      cart: {
        line_items: LINES,
        buyer: { email: ' ada@example.test ', first_name: 'Ada' },
        discounts: { codes: ['SAVE10'] },
        fulfillment: { methods: [] },
        payment: { instruments: [] },
      },
    })

    expect(asked().map(({ method, body }) => [method, body])).toEqual([
      ['POST', { items: [{ variant_id: 'variant_1', quantity: 2 }], email: 'ada@example.test' }],
      ['PATCH', { discount_codes: ['SAVE10'] }],
    ])
    expect(cart.messages.map((message: { code: string }) => message.code)).toEqual(
      Array(3).fill('not_applied'),
    )
  })

  it('keeps the new cart when its codes are refused', async () => {
    const { call } = setup({
      'POST /carts': cartJson(),
      'PATCH /carts/cart_abc': () =>
        Response.json(
          {
            error: {
              code: 'validation_error',
              message: 'List at most 10 discount codes',
              details: { discount_codes: ['List at most 10 discount codes'] },
            },
          },
          { status: 422 },
        ),
    })
    const cart = await call('create_cart', {
      cart: { line_items: LINES, discounts: { codes: ['A'] } },
    })

    expect(cart).toMatchObject({
      id: ID,
      messages: [{ code: 'validation_error', path: '$.discounts.codes' }],
    })
  })
})

describe('the agent behind a cart', () => {
  const create = async (meta: unknown, headers: HeadersInit) => {
    const { call, asked } = setup({ 'POST /carts': cartJson() })
    await call('create_cart', { meta, cart: { line_items: LINES } }, headers)
    return asked()[0].headers
  }

  it('is reported by the package, and nothing the agent sent as a header is passed on', async () => {
    const headers = await create(
      { 'ucp-agent': { profile: 'https://agent.example/.well-known/ucp' } },
      {
        'user-agent': 'ExampleAgent/1.0',
        'x-spree-agent-user-agent': 'Forged/9',
        'x-spree-agent-profile-url': 'https://evil.example/',
        'x-spree-agent-verified': 'true',
        'x-spree-token': 'stolen',
        'x-spree-buyer-ip': '198.51.100.1',
        cookie: 'session=1',
      },
    )

    expect(headers.get('x-spree-agent-user-agent')).toBe('ExampleAgent/1.0')
    expect(headers.get('x-spree-agent-profile-url')).toBe('https://agent.example/.well-known/ucp')
    expect(headers.get('x-spree-agent-verified')).toBe('false')
    expect(headers.has('x-spree-token')).toBe(false)
    expect(headers.has('cookie')).toBe(false)
    expect(headers.has('authorization')).toBe(false)
    expect(headers.get('x-spree-buyer-ip')).toBe('203.0.113.7')
  })

  it('is unknown when the agent names no user agent', async () => {
    const headers = await create(undefined, {})

    expect(headers.get('x-spree-agent-user-agent')).toBe('unknown')
    expect(headers.has('x-spree-agent-profile-url')).toBe(false)
  })

  it('is sent on no other call', async () => {
    const { call, asked } = setup({ 'GET /carts/cart_abc': cartJson() })
    await call('get_cart', { id: ID }, { 'user-agent': 'ExampleAgent/1.0' })

    expect(
      [...asked()[0].headers.keys()].filter((name) => name.startsWith('x-spree-agent')),
    ).toEqual([])
  })

  it('takes only an https profile address, written safely for a header', () => {
    const profile = (value: unknown) => agentProfile({ 'ucp-agent': { profile: value } })

    expect(profile('https://agent.example/p\nx: ü')).toBe('https://agent.example/px:%20%C3%BC')
    for (const refused of ['http://agent.example/', 'https://a:b@agent.example/', 'nope', 7, null])
      expect(profile(refused)).toBeUndefined()
    expect(agentProfile(undefined)).toBeUndefined()
    expect(agentProfile({ 'ucp-agent': 'https://agent.example/' })).toBeUndefined()
  })
})

describe('the id of a cart', () => {
  it('carries the token, and is read back', () => {
    expect(cartId({ id: 'cart_abc', token: TOKEN })).toBe(ID)
    expect(parseCartId(ID)).toEqual({ id: 'cart_abc', token: TOKEN })
  })

  it.each([
    'cart_abc',
    'cart_abc.',
    TOKEN,
    `or_1.${TOKEN}`,
    `cart_abc/../x.${TOKEN}`,
    'cart_abc.tok\r\nen',
    'cart_abc.tok.en',
    7,
    null,
  ])('is not %j', async (id) => {
    expect(parseCartId(id)).toBeNull()
  })

  it.each([
    ['get_cart', {}],
    ['update_cart', { cart: { line_items: LINES } }],
    ['cancel_cart', {}],
    ['get_checkout', {}],
    ['update_checkout', { checkout: { line_items: LINES } }],
    ['cancel_checkout', { meta: CANCEL_META }],
    ['get_order', {}],
  ])('%s finds nothing by the prefixed id alone', async (name, args) => {
    const { call, asked } = setup()
    const answer = await call(name, { id: 'cart_abc', ...args })

    expect(answer.messages[0]).toMatchObject({ code: 'not_found', severity: 'unrecoverable' })
    expect(asked()).toHaveLength(0)
  })
})

describe('get_cart', () => {
  it('reads the cart with its token', async () => {
    const { call, asked } = setup({ 'GET /carts/cart_abc': cartJson() })
    const cart = await call('get_cart', { id: ID })

    expect(cart).toMatchObject({ id: ID, continue_url: LINK })
    expect(asked()).toHaveLength(1)
    expect(asked()[0].headers.get('x-spree-token')).toBe(TOKEN)
  })

  it("never hands on a token other than the agent's own", async () => {
    const { call } = setup({ 'GET /carts/cart_abc': cartJson({ token: 'theBuyersToken' }) })

    expect(JSON.stringify(await call('get_cart', { id: ID }))).not.toContain('theBuyersToken')
  })

  it.each([
    [403, 'access_denied'],
    [401, 'authentication_required'],
  ])('reads a refused token as not found (%i %s)', async (status, code) => {
    const { call, asked } = setup({ 'GET /carts/cart_abc': apiError(status, code, 'No') })
    const answer = await call('get_cart', { id: ID })

    expect(answer.ucp.status).toBe('error')
    expect(answer.messages[0].code).toBe('not_found')
    expect(asked()).toHaveLength(1)
  })

  it('says a completed cart is one', async () => {
    const { call } = setup({
      'GET /carts/cart_abc': missing(),
      'GET /orders/cart_abc': orderJson(),
    })

    expect((await call('get_cart', { id: ID })).messages[0].code).toBe('not_allowed')
  })

  it('answers not found when there is neither a cart nor an order', async () => {
    const { call, asked } = setup()

    expect((await call('get_cart', { id: ID })).messages[0].code).toBe('not_found')
    expect(asked()).toHaveLength(2)
  })

  it('does not call an outage "not found"', async () => {
    const { call } = setup({ 'GET /carts/cart_abc': apiError(500, 'oops', 'Boom') })

    expect((await call('get_cart', { id: ID })).messages[0]).toMatchObject({
      code: 'unavailable',
      severity: 'recoverable',
    })
  })
})

describe('update_cart and update_checkout', () => {
  it.each(['cart', 'checkout'])('sends the whole list of lines for a %s', async (kind) => {
    const { call, asked } = setup({ 'PATCH /carts/cart_abc': cartJson() })
    const answer = await call(`update_${kind}`, { id: ID, [kind]: { line_items: LINES } })

    expect(answer.id).toBe(ID)
    expect(asked().filter((entry) => entry.path !== '/policies')).toHaveLength(1)
    expect(asked()[0].headers.get('x-spree-token')).toBe(TOKEN)
    expect(asked()[0].body).toEqual({
      items: [{ variant_id: 'variant_1', quantity: 2 }],
      replace_items: true,
    })
  })

  it('empties the cart for an empty list, and refuses a payload with no list', async () => {
    const { call, asked } = setup({ 'PATCH /carts/cart_abc': cartJson({ items: [] }) })
    await call('update_cart', { id: ID, cart: { line_items: [] } })
    const refused = await call('update_cart', { id: ID, cart: {} })

    expect(asked()).toHaveLength(1)
    expect(asked()[0].body).toEqual({ items: [], replace_items: true })
    expect(refused.messages[0]).toMatchObject({ code: 'invalid', path: '$.line_items' })
  })

  it("moves the cart to the market of the shopper's country", async () => {
    const { call, asked } = setup({
      'GET /carts/cart_abc': cartJson(),
      'GET /markets/resolve': { id: 'mkt_eu', currency: 'EUR', supported_locales: ['de', 'fr'] },
      'PATCH /carts/cart_abc': cartJson({ currency: 'EUR' }),
    })
    await call('update_cart', {
      id: ID,
      cart: { line_items: LINES, context: { address_country: 'DE', language: 'de' } },
    })

    expect(asked()).toHaveLength(3)
    expect(asked()[2].body).toMatchObject({ market_id: 'mkt_eu', currency: 'EUR', locale: 'de' })
  })

  it('keeps to three calls for a cart completed while it is updated', async () => {
    const { call, asked } = setup({
      'GET /carts/cart_abc': cartJson(),
      'GET /markets/resolve': { id: 'mkt_eu', currency: 'EUR', supported_locales: [] },
      'PATCH /carts/cart_abc': missing(),
    })
    const answer = await call('update_cart', {
      id: ID,
      cart: { line_items: LINES, context: { address_country: 'DE' } },
    })

    expect(answer.messages[0]).toMatchObject({
      code: 'not_found',
      content: expect.stringContaining('get_order'),
    })
    expect(asked()).toHaveLength(3)
  })

  it('leaves out a language the market does not offer, and a country no market sells in', async () => {
    const { call, asked, routes } = setup({
      'GET /carts/cart_abc': cartJson(),
      'GET /markets/resolve': { id: 'mkt_eu', currency: 'EUR', supported_locales: ['fr'] },
      'PATCH /carts/cart_abc': cartJson(),
    })
    const args = {
      id: ID,
      cart: { line_items: LINES, context: { address_country: 'DE', language: 'de' } },
    }
    await call('update_cart', args)
    expect(asked()[2].body).not.toHaveProperty('locale')

    routes['GET /markets/resolve'] = () => missing()
    await call('update_cart', args)
    expect(Object.keys(asked()[5].body)).toEqual(['items', 'replace_items'])
  })

  it('changes only the language when no country is sent, and only to one the store sells in', async () => {
    const { call, asked } = setup({
      'GET /markets': { data: [{ id: 'mkt_eu', supported_locales: ['de', 'fr'] }] },
      'PATCH /carts/cart_abc': cartJson(),
    })
    const send = (language: string) =>
      call('update_cart', { id: ID, cart: { line_items: LINES, context: { language } } })

    await send('de')
    expect(asked()).toHaveLength(2)
    expect(asked()[1].body).toEqual({
      items: [{ variant_id: 'variant_1', quantity: 2 }],
      replace_items: true,
      locale: 'de',
    })

    await send('pl')
    expect(asked()[3].body).not.toHaveProperty('locale')
  })

  it.each([{}, { address_country: 'DE' }])(
    'refuses to change a completed checkout, given %j',
    async (context) => {
      const { call, asked } = setup({
        'GET /carts/cart_abc': missing(),
        'PATCH /carts/cart_abc': missing(),
        'GET /orders/cart_abc': orderJson(),
      })
      const answer = await call('update_checkout', {
        id: ID,
        checkout: { line_items: LINES, context },
      })

      expect(answer.messages[0]).toMatchObject({ code: 'not_allowed' })
      expect(asked()).toHaveLength(2)
    },
  )

  it('does not take a missing variant for a missing cart', async () => {
    const { call, asked } = setup({
      'PATCH /carts/cart_abc': apiError(404, 'variant_not_found', 'Variant not found'),
    })
    const answer = await call('update_cart', { id: ID, cart: { line_items: LINES } })

    expect(answer.messages[0].code).toBe('item_unavailable')
    expect(asked()).toHaveLength(1)
  })
})

describe('create_checkout and get_checkout', () => {
  it('hands the buyer to the store, since nothing is paid in the agent', async () => {
    const { call } = setup({ 'POST /carts': cartJson() })
    const checkout = await call('create_checkout', { checkout: { line_items: LINES } })

    expect(checkout).toMatchObject({
      ucp: {
        status: 'success',
        capabilities: {
          'dev.ucp.shopping.checkout': [{ version: '2026-08-25' }],
          'dev.ucp.shopping.discount': [{ version: '2026-08-25' }],
          'dev.ucp.shopping.fulfillment': [{ version: '2026-08-25' }],
        },
        payment_handlers: {},
      },
      id: ID,
      status: 'requires_escalation',
      links: [],
      continue_url: LINK,
      messages: [{ type: 'error', code: 'buyer_handoff', severity: 'requires_buyer_input' }],
    })
  })

  it('starts one from a cart, whose contents win over what is sent beside it', async () => {
    const { call, asked } = setup({ 'GET /carts/cart_abc': cartJson() })
    const checkout = await call('create_checkout', {
      checkout: { cart_id: ID, line_items: [{ item: { id: 'variant_9' }, quantity: 9 }] },
    })

    expect(checkout).toMatchObject({ id: ID, status: 'requires_escalation' })
    expect(asked().map((entry) => entry.path)).toEqual(['/carts/cart_abc', '/policies'])
  })

  it('answers not found for a cart id that names none', async () => {
    const { call, asked } = setup()
    const answer = await call('create_checkout', { checkout: { cart_id: 'cart_abc' } })

    expect(answer.messages[0].code).toBe('not_found')
    expect(asked()).toHaveLength(0)
  })

  it('is incomplete while it has no items', async () => {
    const { call } = setup({ 'GET /carts/cart_abc': cartJson({ items: [] }) })

    expect(await call('get_checkout', { id: ID })).toMatchObject({
      status: 'incomplete',
      line_items: [],
      messages: [{ code: 'empty_cart', severity: 'recoverable', path: '$.line_items' }],
    })
  })

  it('says the buyer cannot finish here when the store has no storefront address', async () => {
    const { call } = setup({
      'GET /store': STORE_RECORD,
      'GET /carts/cart_abc': cartJson(),
    })
    const checkout = await call('get_checkout', { id: ID })

    expect(checkout).toMatchObject({
      status: 'incomplete',
      messages: [{ code: 'checkout_unavailable', severity: 'unrecoverable' }],
    })
    expect(checkout).not.toHaveProperty('continue_url')
  })

  it('reads as completed once the cart became an order', async () => {
    const { call, asked } = setup({
      'GET /carts/cart_abc': missing(),
      'GET /orders/cart_abc': orderJson(),
    })
    const checkout = await call('get_checkout', { id: ID })

    expect(checkout).toMatchObject({
      id: ID,
      status: 'completed',
      order: { id: ID, label: 'R1001', permalink_url: ORDER_LINK },
    })
    expect(checkout).not.toHaveProperty('continue_url')
    expect(asked()).toHaveLength(2)
  })
})

const ADDRESS = {
  id: 'addr_1',
  first_name: 'Ada',
  last_name: 'Lovelace',
  address1: '1 Main Street',
  address2: null,
  city: 'New York',
  postal_code: '10001',
  state_code: 'NY',
  country_code: 'US',
  phone: '+12125550100',
}
const DESTINATION = {
  id: 'addr_1',
  type: 'shipping_address',
  first_name: 'Ada',
  last_name: 'Lovelace',
  street_address: '1 Main Street',
  address_locality: 'New York',
  address_region: 'NY',
  postal_code: '10001',
  address_country: 'US',
  phone_number: '+12125550100',
}

function rateJson(id: string, overrides: Record<string, unknown> = {}) {
  return {
    id,
    name: 'Standard',
    cost: '5.00',
    total: '5.00',
    additional_tax_total: '0.40',
    carrier: null,
    estimated_delivery_date: null,
    unpriced: false,
    delivery_method: { pickup_point: false },
    ...overrides,
  }
}

function parcelJson(overrides: Record<string, unknown> = {}) {
  return {
    id: 'ful_1',
    fulfillment_type: 'shipping',
    items: [{ item_id: 'li_1', variant_id: 'variant_1', quantity: 2 }],
    selected_delivery_rate_id: 'dr_1',
    delivery_rates: [
      rateJson('dr_1'),
      rateJson('dr_2', {
        name: 'Express',
        carrier: 'UPS',
        cost: '15.00',
        total: '15.00',
        additional_tax_total: '0.00',
        estimated_delivery_date: '2026-12-28',
      }),
    ],
    ...overrides,
  }
}

const requirement = (code: string) => ({ step: 'x', field: 'x', code, message: `About ${code}` })
const READY = { shipping_address: ADDRESS, fulfillments: [parcelJson()] }
const update = (checkout: Record<string, unknown>) => ({
  id: ID,
  checkout: { line_items: LINES, ...checkout },
})
const shipping = (method: Record<string, unknown>) => ({
  fulfillment: { methods: [{ type: 'shipping', ...method }] },
})

describe('what a checkout is missing', () => {
  it.each([
    ['email_required', 'email_required', '$.buyer.email'],
    ['ship_address_required', 'ship_address_required', '$.fulfillment.methods[0].destinations'],
    [
      'ship_address_outside_market',
      'address_undeliverable',
      '$.fulfillment.methods[0].destinations[0]',
    ],
    ['delivery_method_required', 'delivery_method_required', '$.fulfillment.methods[0].groups'],
    ['not_orderable', 'item_unavailable', '$.line_items'],
    ['quantity_rule_violated', 'quantity_rule_violated', '$.line_items'],
    ['order_minimum_not_met', 'order_minimum_not_met', '$.line_items'],
  ])('asks the agent for %s', async (missing, code, path) => {
    const { call } = setup({
      'GET /carts/cart_abc': cartJson({
        requirements: [requirement(missing), requirement('payment_required')],
      }),
    })

    expect(await call('get_checkout', { id: ID })).toMatchObject({
      status: 'incomplete',
      messages: [{ type: 'error', code, path, severity: 'recoverable' }],
      continue_url: LINK,
    })
  })

  it.each([
    'po_number_required',
    'custom_field_required',
    'something_an_extension_asks',
    'constructor',
  ])('sends the buyer to the store for %s', async (code) => {
    const { call } = setup({
      'GET /carts/cart_abc': cartJson({
        requirements: [requirement('email_required'), requirement(code)],
      }),
    })

    expect(await call('get_checkout', { id: ID })).toMatchObject({
      status: 'requires_escalation',
      messages: [{ severity: 'recoverable' }, { code, severity: 'requires_buyer_input' }],
    })
  })

  it('asks for no delivery option while there is none to choose', async () => {
    const { call, routes } = setup({
      'GET /carts/cart_abc': cartJson({
        requirements: [
          requirement('ship_address_required'),
          requirement('delivery_method_required'),
        ],
      }),
    })
    const codes = async () =>
      (await call('get_checkout', { id: ID })).messages.map(({ code }: { code: string }) => code)
    expect(await codes()).toEqual(['ship_address_required'])

    routes['GET /carts/cart_abc'] = cartJson({
      shipping_address: ADDRESS,
      fulfillments: [],
      requirements: [requirement('delivery_method_required')],
    })
    const checkout = await call('get_checkout', { id: ID })
    expect(checkout).toMatchObject({
      status: 'incomplete',
      messages: [
        { code: 'address_undeliverable', path: '$.fulfillment.methods[0].destinations[0]' },
      ],
    })
    expect(checkout.fulfillment.methods[0].destinations).toEqual([DESTINATION])
  })

  it('hands over a checkout that lacks only the payment', async () => {
    const { call } = setup({
      'GET /carts/cart_abc': cartJson({
        ...READY,
        requirements: [requirement('payment_required')],
      }),
    })

    expect(await call('get_checkout', { id: ID })).toMatchObject({
      status: 'requires_escalation',
      messages: [{ code: 'buyer_handoff', severity: 'requires_buyer_input' }],
    })
  })
})

describe('the delivery of a checkout', () => {
  it('is one shipping method, with a group per parcel and an option per rate', async () => {
    const { call } = setup({ 'GET /carts/cart_abc': cartJson(READY) })
    const checkout = await call('get_checkout', { id: ID })

    expect(checkout.buyer).toEqual({
      email: 'buyer@example.test',
      first_name: 'Ada',
      last_name: 'Lovelace',
      phone_number: '+12125550100',
    })
    expect(checkout.fulfillment).toEqual({
      methods: [
        {
          id: 'shipping',
          type: 'shipping',
          line_item_ids: ['li_1'],
          destinations: [DESTINATION],
          selected_destination_id: 'addr_1',
          groups: [
            {
              id: 'ful_1',
              line_item_ids: ['li_1'],
              selected_option_id: 'dr_1',
              options: [
                {
                  id: 'dr_1',
                  title: 'Standard',
                  totals: [
                    { type: 'fulfillment', amount: 500 },
                    { type: 'tax', amount: 40 },
                    { type: 'total', amount: 540 },
                  ],
                },
                {
                  id: 'dr_2',
                  title: 'Express',
                  carrier: 'UPS',
                  latest_fulfillment_time: '2026-12-28T23:59:59.000Z',
                  totals: [
                    { type: 'fulfillment', amount: 1500 },
                    { type: 'total', amount: 1500 },
                  ],
                },
              ],
            },
          ],
        },
      ],
    })
  })

  it('keeps a fully discounted selection on its own parcel when the total stays the same', async () => {
    const first = parcelJson()
    const second = parcelJson({
      id: 'ful_2',
      items: [{ item_id: 'li_2', variant_id: 'variant_2', quantity: 1 }],
      delivery_rates: [rateJson('dr_3', { total: '0.00', additional_tax_total: '0.00' })],
      selected_delivery_rate_id: null,
    })
    const cart = cartJson({
      ...READY,
      items: [
        lineJson('li_1', { total: '50.00' }),
        lineJson('li_2', { variant_id: 'variant_2', quantity: 1, total: '25.00' }),
      ],
      item_total: '75.00',
      delivery_total: '5.00',
      discount_total: '0.00',
      additional_tax_total: '0.40',
      fee_total: '0.00',
      total: '80.40',
      fulfillments: [first, second],
    })
    const { call, routes } = setup({ 'GET /carts/cart_abc': cart })
    const before = await call('get_checkout', { id: ID })
    expect(before.fulfillment.methods[0].groups).toMatchObject([
      { id: 'ful_1', selected_option_id: 'dr_1' },
      { id: 'ful_2', selected_option_id: null },
    ])
    expect(before.messages).toContainEqual(
      expect.objectContaining({
        code: 'delivery_method_required',
        path: '$.fulfillment.methods[0].groups[1].selected_option_id',
      }),
    )

    routes['GET /carts/cart_abc'] = {
      ...cart,
      delivery_total: '10.00',
      discount_total: '-5.00',
      fulfillments: [first, { ...second, selected_delivery_rate_id: 'dr_3' }],
    }
    const after = await call('get_checkout', { id: ID })
    expect(after.fulfillment.methods[0].groups).toMatchObject([
      { id: 'ful_1', selected_option_id: 'dr_1' },
      { id: 'ful_2', selected_option_id: 'dr_3' },
    ])
    const total = { type: 'total', amount: 8040 }
    expect(before.totals).toContainEqual(total)
    expect(after.totals).toContainEqual(total)
  })

  it('shows what a promotion takes off a delivery option', async () => {
    const { call } = setup({
      'GET /carts/cart_abc': cartJson({
        ...READY,
        fulfillments: [parcelJson({ delivery_rates: [rateJson('dr_1', { total: '0.00' })] })],
      }),
    })
    const checkout = await call('get_checkout', { id: ID })

    expect(checkout.fulfillment.methods[0].groups[0].options[0].totals).toEqual([
      { type: 'fulfillment', amount: 500 },
      { type: 'discount', amount: -500 },
      { type: 'total', amount: 0 },
    ])
  })

  it('names the lines to ship before there is an address, and nothing for a download', async () => {
    const { call, routes } = setup({
      'GET /carts/cart_abc': cartJson({ requirements: [requirement('ship_address_required')] }),
    })
    expect((await call('get_checkout', { id: ID })).fulfillment).toEqual({
      methods: [{ id: 'shipping', type: 'shipping', line_item_ids: ['li_1'] }],
    })

    routes['GET /carts/cart_abc'] = cartJson({
      fulfillments: [parcelJson({ fulfillment_type: 'digital' })],
    })
    expect(await call('get_checkout', { id: ID })).not.toHaveProperty('fulfillment')
  })

  it.each([
    ['a pickup point', { delivery_method: { pickup_point: true } }],
    ['a price set later', { unpriced: true }],
  ])('leaves out %s, which only the buyer can settle', async (_, rate) => {
    const { call, routes } = setup({
      'GET /carts/cart_abc': cartJson({
        ...READY,
        fulfillments: [parcelJson({ delivery_rates: [rateJson('dr_1', rate), rateJson('dr_2')] })],
      }),
    })
    const path = '$.fulfillment.methods[0].groups[0].selected_option_id'
    const checkout = await call('get_checkout', { id: ID })
    expect(checkout.fulfillment.methods[0].groups[0]).toMatchObject({
      selected_option_id: null,
      options: [{ id: 'dr_2' }],
    })
    expect(checkout).toMatchObject({
      status: 'incomplete',
      messages: [{ code: 'delivery_method_required', severity: 'recoverable', path }],
    })

    routes['GET /carts/cart_abc'] = cartJson({
      ...READY,
      fulfillments: [parcelJson({ delivery_rates: [rateJson('dr_1', rate)] })],
    })
    expect(await call('get_checkout', { id: ID })).toMatchObject({
      status: 'requires_escalation',
      messages: [{ code: 'delivery_choice_required', path }],
    })
  })

  it('saves the address, the delivery and the codes in one update', async () => {
    const { call, asked } = setup({
      'GET /markets/resolve': { id: 'mkt_1', currency: 'USD', supported_locales: ['en'] },
      'PATCH /carts/cart_abc': cartJson(READY),
      'GET /policies': page([]),
    })
    const checkout = await call(
      'update_checkout',
      update({
        buyer: { email: 'ada@example.test', first_name: 'Ada', last_name: 'Lovelace' },
        context: { address_country: 'DE' },
        discounts: { codes: [] },
        ...shipping({
          destinations: [
            {
              street_address: '1 Main Street',
              address_locality: 'New York',
              address_region: 'New York',
              postal_code: '10001',
              address_country: 'us',
              phone_number: '+12125550100',
            },
          ],
          groups: [{ id: 'ful_1', selected_option_id: 'dr_2' }, { id: 'ful_2' }],
        }),
      }),
    )

    expect(checkout.messages).toContainEqual(
      expect.objectContaining({ type: 'info', code: 'check_delivery_option' }),
    )
    expect(asked()).toHaveLength(3)
    const patch = asked().find((entry) => entry.method === 'PATCH')
    // The address decides the market; the context only guesses it.
    expect(patch?.headers.get('x-spree-country')).toBe('US')
    expect(patch?.body).toEqual({
      market_id: 'mkt_1',
      currency: 'USD',
      items: [{ variant_id: 'variant_1', quantity: 2 }],
      replace_items: true,
      email: 'ada@example.test',
      shipping_address: {
        first_name: 'Ada',
        last_name: 'Lovelace',
        phone: '+12125550100',
        address1: '1 Main Street',
        address2: '',
        city: 'New York',
        postal_code: '10001',
        state_code: '',
        state_name: 'New York',
        country_code: 'US',
      },
      fulfillments: [{ id: 'ful_1', selected_delivery_rate_id: 'dr_2' }],
      discount_codes: [],
    })
  })

  it('keeps the market of a saved address, whatever country the context guesses', async () => {
    const { call, asked } = setup({
      'GET /carts/cart_abc': cartJson(READY),
      'GET /markets/resolve': { id: 'mkt_1', currency: 'USD', supported_locales: ['en'] },
      'PATCH /carts/cart_abc': cartJson(READY),
    })
    const context = { address_country: 'DE' }
    await call('update_cart', { id: ID, cart: { line_items: LINES, context } })
    expect(asked()).toHaveLength(3)
    expect(asked()[1].query.get('country')).toBe('US')

    // A checkout also reads the policies, so it takes the market from an address alone.
    await call('update_checkout', update({ context }))
    const [patch, policies, ...rest] = asked().slice(3)
    expect(patch.body).not.toHaveProperty('market_id')
    expect(policies.path).toBe('/policies')
    expect(rest).toEqual([])
  })

  it('leaves the saved name and phone number alone when an address comes without them', async () => {
    const { call, asked } = setup({ 'PATCH /carts/cart_abc': cartJson(READY) })
    await call(
      'update_checkout',
      update(shipping({ destinations: [{ street_address: '2 Main Street' }] })),
    )

    const { shipping_address: sent } = asked()[0].body
    expect(sent).toMatchObject({ address1: '2 Main Street', city: '' })
    for (const field of ['first_name', 'last_name', 'phone']) expect(sent).not.toHaveProperty(field)
  })

  it('takes the selected destination, and changes nothing for one named by its id alone', async () => {
    const { call, asked } = setup({ 'PATCH /carts/cart_abc': cartJson(READY) })
    const second = { id: 'b', street_address: '2 Main Street', address_region: 'NY' }
    const checkout = await call(
      'update_checkout',
      update(
        shipping({
          destinations: [{ id: 'a', street_address: '1 Main Street' }, second],
          selected_destination_id: 'b',
        }),
      ),
    )
    expect(asked()[0].body.shipping_address).toMatchObject({
      address1: '2 Main Street',
      state_code: 'NY',
      state_name: '',
    })
    expect(checkout.messages).toContainEqual(
      expect.objectContaining({ code: 'not_applied', content: expect.stringContaining('one') }),
    )

    await call('update_checkout', update(shipping({ destinations: [{ id: 'addr_1' }] })))
    expect(
      asked()
        .filter((entry) => entry.method === 'PATCH')
        .at(-1)?.body,
    ).not.toHaveProperty('shipping_address')
  })

  it.each([
    [{ buyer: 'Ada' }, '$.buyer'],
    [{ buyer: { email: 7 } }, '$.buyer.email'],
    [{ discounts: { codes: 'SAVE10' } }, '$.discounts.codes'],
    [{ fulfillment: { methods: {} } }, '$.fulfillment.methods'],
    [shipping({ type: 'pickup' }), '$.fulfillment.methods[0].type'],
    [{ fulfillment: { methods: [{}, {}] } }, '$.fulfillment.methods'],
    [
      shipping({ destinations: [{ address_locality: 7 }] }),
      '$.fulfillment.methods[0].destinations[0].address_locality',
    ],
    [shipping({ groups: [{ selected_option_id: 'dr_1' }] }), '$.fulfillment.methods[0].groups[0]'],
  ])('refuses %j without calling the store', async (details, path) => {
    const { call, asked } = setup()
    const answer = await call('update_checkout', update(details))

    expect(answer).toMatchObject({
      ucp: { status: 'error' },
      messages: [{ code: 'invalid', severity: 'recoverable', path }],
    })
    expect(asked()).toHaveLength(0)
  })

  it.each([
    ['email', '$.buyer.email'],
    ['ship_address.postal_code', '$.fulfillment.methods[0].destinations[0].postal_code'],
    ['ship_address.address1', '$.fulfillment.methods[0].destinations[0].street_address'],
    ['fulfillments', '$.fulfillment.methods[0].groups'],
  ])('says where %s was refused', async (field, path) => {
    const error = { code: 'validation_error', message: 'No good', details: { [field]: ['no'] } }
    const { call } = setup({
      'PATCH /carts/cart_abc': () => Response.json({ error }, { status: 422 }),
    })

    expect((await call('update_checkout', update({}))).messages).toEqual([
      {
        type: 'error',
        code: 'validation_error',
        content: 'No good',
        severity: 'recoverable',
        path,
      },
    ])
  })
})

describe('discount codes', () => {
  it('shows what is applied, and names a refused code where it was sent', async () => {
    const { call } = setup({
      'PATCH /carts/cart_abc': cartJson({
        discounts: [
          { name: 'Ten off', code: 'save10', amount: '-10.00' },
          { name: 'Winter sale', code: null, amount: '-5.00' },
          { name: 'Free gift', code: null, amount: '0.00' },
        ],
        warnings: [
          { code: 'coupon_code_expired', message: 'Expired', discount_code: 'old' },
          { code: 'coupon_code_not_found', message: 'Unknown', discount_code: 'nope' },
          { code: 'discount_code_not_kept', message: 'Not kept', discount_code: 'big' },
        ],
      }),
    })
    const codes = ['SAVE10', 'OLD', 'NOPE', 'BIG']
    const cart = await call('update_cart', {
      id: ID,
      cart: { line_items: LINES, discounts: { codes } },
    })

    expect(cart.discounts).toEqual({
      codes,
      applied: [
        { title: 'Ten off', amount: 1000, code: 'save10' },
        { title: 'Winter sale', amount: 500, automatic: true },
      ],
    })
    expect(cart.messages).toEqual([
      {
        type: 'warning',
        code: 'discount_code_expired',
        content: 'Expired',
        path: '$.discounts.codes[1]',
      },
      {
        type: 'warning',
        code: 'discount_code_invalid',
        content: 'Unknown',
        path: '$.discounts.codes[2]',
      },
      {
        type: 'warning',
        code: 'discount_code_combination_disallowed',
        content: 'Not kept',
        path: '$.discounts.codes[3]',
      },
    ])
  })

  it('lists the codes a cart holds, with one that waits for the cart to qualify', async () => {
    const { call } = setup({
      'GET /carts/cart_abc': cartJson({
        coupon_code: 'BIG',
        discounts: [{ name: 'Ten off', code: 'save10', amount: '-10.00' }],
      }),
    })

    expect((await call('get_cart', { id: ID })).discounts.codes).toEqual(['save10', 'BIG'])
  })
})

describe('a checkout started from a cart', () => {
  const details = {
    cart_id: ID,
    buyer: { email: 'ada@example.test' },
    discounts: { codes: ['SAVE10'] },
    ...shipping({ destinations: [{ street_address: '1 Main Street' }] }),
  }

  it('adds what the cart does not have', async () => {
    const { call, asked } = setup({
      'GET /carts/cart_abc': cartJson({ email: null }),
      'PATCH /carts/cart_abc': cartJson(READY),
    })
    await call('create_checkout', { checkout: details })

    expect(asked()).toHaveLength(3)
    expect(asked()[1].body).toMatchObject({
      email: 'ada@example.test',
      discount_codes: ['SAVE10'],
      shipping_address: { address1: '1 Main Street' },
    })
  })

  it("keeps the cart's own buyer and codes", async () => {
    const { call, asked } = setup({
      'GET /carts/cart_abc': cartJson({ coupon_code: 'own' }),
      'PATCH /carts/cart_abc': cartJson(READY),
    })
    await call('create_checkout', { checkout: details })

    expect(Object.keys(asked()[1].body)).toEqual(['shipping_address'])
  })

  it('is still a checkout when the address is refused', async () => {
    const { call } = setup({
      'GET /carts/cart_abc': cartJson(),
      'PATCH /carts/cart_abc': () => apiError(422, 'validation_error', 'Not sold there'),
    })
    const checkout = await call('create_checkout', { checkout: details })

    expect(checkout).toMatchObject({ id: ID, ucp: { status: 'success' } })
    expect(checkout.messages).toContainEqual(expect.objectContaining({ content: 'Not sold there' }))
  })

  it("sends an address of another market on to update_checkout, which leaves the cart's", async () => {
    const error = {
      code: 'processing_error',
      message: 'This order cannot be shipped to Germany.',
      details: { code: 'ship_address_outside_market' },
    }
    const { call, asked } = setup({
      'GET /carts/cart_abc': cartJson(),
      'PATCH /carts/cart_abc': () => Response.json({ error }, { status: 422 }),
    })
    const checkout = await call('create_checkout', { checkout: details })

    expect(asked()).toHaveLength(3)
    expect(checkout.messages).toContainEqual(
      expect.objectContaining({
        content: expect.stringContaining('update_checkout'),
        path: '$.fulfillment.methods[0].destinations[0]',
      }),
    )
  })
})

describe('the links of a checkout', () => {
  const policy = (name: string, slug: string, body: string | null = 'Text') => ({
    name,
    slug,
    body,
  })

  it("are the store's written policies", async () => {
    const { call } = setup({
      'GET /carts/cart_abc': cartJson(),
      'GET /policies': page([
        policy('Privacy Policy', 'privacy-policy'),
        policy('Returns Policy', 'returns-policy'),
        policy('Shipping Policy', 'shipping-policy', null),
        policy('Cookies', 'cookie-notice'),
      ]),
    })

    expect((await call('get_checkout', { id: ID })).links).toEqual([
      {
        type: 'privacy_policy',
        url: 'https://shop.example.test/policies/privacy-policy',
        title: 'Privacy Policy',
      },
      {
        type: 'refund_policy',
        url: 'https://shop.example.test/policies/returns-policy',
        title: 'Returns Policy',
      },
      {
        type: 'cookie_notice',
        url: 'https://shop.example.test/policies/cookie-notice',
        title: 'Cookies',
      },
    ])
  })

  it('are left out when they cannot be read, and never cost the checkout', async () => {
    const { call } = setup({
      'GET /carts/cart_abc': cartJson(),
      'GET /policies': () => apiError(500, 'oops', 'Boom'),
    })

    expect(await call('get_checkout', { id: ID })).toMatchObject({ id: ID, links: [] })
  })
})

describe('cancel_cart and cancel_checkout', () => {
  it('answers with the cart as it was, with no link that opens nothing', async () => {
    const { call, asked } = setup({
      'GET /carts/cart_abc': cartJson(),
      'DELETE /carts/cart_abc': () => new Response(null, { status: 204 }),
    })
    const cart = await call('cancel_cart', { id: ID })

    expect(cart.line_items).toHaveLength(1)
    expect(cart).not.toHaveProperty('continue_url')
    expect(asked().map((entry) => entry.method)).toEqual(['GET', 'DELETE'])
    expect(asked()[1].headers.get('x-spree-token')).toBe(TOKEN)
  })

  it('answers a cancelled checkout as canceled', async () => {
    const { call } = setup({
      'GET /carts/cart_abc': cartJson(),
      'DELETE /carts/cart_abc': () => new Response(null, { status: 204 }),
    })
    const checkout = await call('cancel_checkout', { meta: CANCEL_META, id: ID })

    expect(checkout).toMatchObject({ status: 'canceled', links: [] })
    expect(checkout).not.toHaveProperty('continue_url')
    expect(checkout).not.toHaveProperty('messages')
  })

  it('needs an idempotency key to cancel a checkout', async () => {
    const { call, asked } = setup()
    const answer = await call('cancel_checkout', { meta: {}, id: ID })

    expect(answer.messages[0]).toMatchObject({ code: 'invalid', severity: 'recoverable' })
    expect(asked()).toHaveLength(0)
  })

  it('deletes nothing it could not read', async () => {
    const { call, asked } = setup({ 'GET /carts/cart_abc': apiError(500, 'oops', 'Boom') })

    expect((await call('cancel_cart', { id: ID })).ucp.status).toBe('error')
    expect(asked().map((entry) => entry.method)).toEqual(['GET'])
  })

  it('does not cancel a checkout that completed meanwhile', async () => {
    const { call, asked } = setup({
      'GET /carts/cart_abc': cartJson(),
      'DELETE /carts/cart_abc': () => missing(),
      'GET /orders/cart_abc': orderJson(),
    })
    const answer = await call('cancel_checkout', { meta: CANCEL_META, id: ID })

    expect(answer.messages[0].code).toBe('not_allowed')
    expect(asked()).toHaveLength(3)
  })
})

describe('get_order', () => {
  const read = async (order: unknown) => {
    const { call, asked } = setup({ 'GET /orders/cart_abc': order })
    const answer = await call('get_order', { id: ID })
    expect(asked()).toHaveLength(1)
    expect(asked()[0].headers.get('x-spree-token')).toBe(TOKEN)
    return answer
  }

  it("reads the order through the cart, with what has shipped and none of the buyer's details", async () => {
    const order = await read(
      orderJson({
        items: [lineJson('li_1'), lineJson('li_2', { quantity: 1 })],
        manual_discounts: [{ amount: '-2.50' }],
        fulfillments: [
          {
            id: 'ful_1',
            status: 'delivered',
            fulfillment_type: 'shipping',
            tracking: '1Z9',
            tracking_url: 'https://track.example.test/1Z9',
            fulfilled_at: '2026-12-21T10:00:00Z',
            delivered_at: '2026-12-22T10:00:00Z',
            items: [{ item_id: 'li_1', variant_id: 'variant_1', quantity: 1 }],
          },
          {
            id: 'ful_2',
            status: 'unfulfilled',
            fulfillment_type: 'shipping',
            fulfilled_at: null,
            delivered_at: null,
            items: [{ item_id: 'li_2', variant_id: 'variant_1', quantity: 1 }],
          },
        ],
      }),
    )

    expect(order).toMatchObject({
      ucp: { capabilities: { 'dev.ucp.shopping.order': [{ version: '2026-08-25' }] } },
      id: ID,
      checkout_id: ID,
      permalink_url: ORDER_LINK,
      label: 'R1001',
      currency: 'USD',
    })
    expect(order.line_items.map((line: any) => [line.id, line.status, line.quantity])).toEqual([
      ['li_1', 'partial', { total: 2, fulfilled: 1 }],
      ['li_2', 'processing', { total: 1, fulfilled: 0 }],
    ])
    const parcel = {
      line_items: [{ id: 'li_1', quantity: 1 }],
      tracking_number: '1Z9',
      tracking_url: 'https://track.example.test/1Z9',
    }
    expect(order.fulfillment.events).toEqual([
      { id: 'ful_1', type: 'shipped', occurred_at: '2026-12-21T10:00:00.000Z', ...parcel },
      {
        id: 'ful_1-delivered',
        type: 'delivered',
        occurred_at: '2026-12-22T10:00:00.000Z',
        ...parcel,
      },
    ])
    expect(order.totals).toContainEqual({ type: 'discount', amount: -750 })
    expect(JSON.stringify(order)).not.toMatch(/Ada|Secret Street|buyer@example\.test|555/)
  })

  it('marks every line of a canceled order removed', async () => {
    const order = await read(orderJson({ fulfillment_status: 'canceled' }))

    expect(order.line_items[0]).toMatchObject({
      status: 'removed',
      quantity: { total: 0, fulfilled: 0 },
    })
  })

  it('shows a checkout divided between sellers as one purchase', async () => {
    const { items, fulfillments, manual_discounts, ...group } = orderJson({ number: 'G1' })
    const order = await read({
      ...group,
      orders: [
        orderJson({ fulfillment_status: 'canceled' }),
        orderJson({
          items: [lineJson('li_2')],
          fulfillments: [
            {
              id: 'ful_2',
              status: 'fulfilled',
              fulfillment_type: 'digital',
              fulfilled_at: '2026-12-21T10:00:00Z',
              items: [{ item_id: 'li_2', quantity: 2 }],
            },
          ],
        }),
      ],
    })

    expect(order.label).toBe('G1')
    expect(order.line_items.map((line: any) => [line.id, line.status])).toEqual([
      ['li_1', 'removed'],
      ['li_2', 'fulfilled'],
    ])
    expect(order.fulfillment.events.map((event: any) => event.type)).toEqual(['fulfilled'])
  })

  it("does not report a divided checkout as placed until every seller's order is", async () => {
    const { items, fulfillments, manual_discounts, ...group } = orderJson({ number: 'G1' })
    const { call } = setup({
      'GET /carts/cart_abc': missing(),
      'GET /orders/cart_abc': {
        ...group,
        orders: [orderJson(), orderJson({ completed_at: null })],
      },
    })

    const checkout = await call('get_checkout', { id: ID })
    expect(checkout.status).toBe('complete_in_progress')
    expect(checkout).not.toHaveProperty('order')
    expect((await call('get_order', { id: ID })).messages[0]).toMatchObject({
      code: 'order_in_progress',
      severity: 'recoverable',
    })
  })

  it('names no order page when the storefront has none', async () => {
    const { call } = setup(
      { 'GET /carts/cart_abc': missing(), 'GET /orders/cart_abc': orderJson() },
      { checkoutPath },
    )

    expect(await call('get_order', { id: ID })).not.toHaveProperty('permalink_url')
    expect((await call('get_checkout', { id: ID })).order).toEqual({ id: ID, label: 'R1001' })
  })

  it('answers not found before the checkout is paid', async () => {
    const answer = await read((_: Call) => apiError(404, 'order_not_found', 'No'))

    expect(answer.messages[0]).toMatchObject({ code: 'not_found', severity: 'unrecoverable' })
  })
})

it.each([
  ['create_cart', { cart: { line_items: LINES } }],
  ['get_cart', { id: ID }],
  ['update_cart', { id: ID, cart: { line_items: LINES } }],
])('still answers %s with the cart when checkoutPath fails, and logs it', async (name, args) => {
  const log = vi.spyOn(console, 'error').mockImplementation(() => {})
  const { call } = setup(
    {
      'POST /carts': cartJson(),
      'GET /carts/cart_abc': cartJson(),
      'PATCH /carts/cart_abc': cartJson(),
    },
    { checkoutPath: () => 'cart/resume' },
  )
  const cart = await call(name, args)

  expect(cart.id).toBe(ID)
  expect(cart).not.toHaveProperty('continue_url')
  expect(log).toHaveBeenCalledWith(expect.stringContaining('checkoutPath'), expect.any(TypeError))
  log.mockRestore()
})

it('still answers with the order when orderPath fails, and logs it', async () => {
  const log = vi.spyOn(console, 'error').mockImplementation(() => {})
  const { call } = setup(
    { 'GET /orders/cart_abc': orderJson() },
    {
      orderPath: () => {
        throw new Error('no such page')
      },
    },
  )
  const order = await call('get_order', { id: ID })

  expect(order.label).toBe('R1001')
  expect(order).not.toHaveProperty('permalink_url')
  expect(log).toHaveBeenCalledWith(expect.stringContaining('orderPath'), expect.any(Error))
  log.mockRestore()
})

it('sends a Store API 429 on a cart back as one', async () => {
  const { client } = stubApi({
    'GET /store': STORE,
    'POST /carts': apiError(429, 'rate_limit_exceeded', 'Slow down', { 'Retry-After': '9' }),
  })
  const response = await callTool(handlerFor(client), 'create_cart', {
    cart: { line_items: LINES },
  })

  expect(response.status).toBe(429)
})

it('answers with a cart it saved when a later call meets a 429', async () => {
  const limited = () => apiError(429, 'rate_limit_exceeded', 'Slow down', { 'Retry-After': '9' })
  const { call, routes } = setup({
    'POST /carts': cartJson(),
    'PATCH /carts/cart_abc': limited,
  })
  const cart = await call('create_cart', {
    cart: { line_items: LINES, discounts: { codes: ['SAVE10'] } },
  })
  expect(cart).toMatchObject({ id: ID, messages: [{ code: 'rate_limit_exceeded' }] })

  routes['PATCH /carts/cart_abc'] = cartJson()
  routes['GET /policies'] = limited
  expect(await call('update_checkout', update({}))).toMatchObject({ id: ID, links: [] })

  // The policies are read before a checkout is created.
  routes['POST /carts'] = cartJson()
  expect(await call('create_checkout', { checkout: { line_items: LINES } })).toMatchObject({
    id: ID,
    links: [],
  })
})

it('answers with a cart it saved when the key is refused right after', async () => {
  const log = vi.spyOn(console, 'error').mockImplementation(() => {})
  const { call } = setup({
    'POST /carts': cartJson(),
    'PATCH /carts/cart_abc': apiError(401, 'invalid_token', 'Valid API key required'),
  })
  const cart = await call('create_cart', {
    cart: { line_items: LINES, discounts: { codes: ['SAVE10'] } },
  })

  expect(cart).toMatchObject({ id: ID, messages: [{ code: 'unavailable' }] })
  expect(log).toHaveBeenCalledWith(expect.stringContaining('publishable key'))
  log.mockRestore()
})

it('answers with a cart it saved before the time limit of the request ends', async () => {
  const timeout = AbortSignal.timeout.bind(AbortSignal)
  const spy = vi
    .spyOn(AbortSignal, 'timeout')
    .mockImplementation((ms) => timeout(ms === REQUEST_TIMEOUT_MS - ANSWER_RESERVE_MS ? 20 : ms))
  const { call } = setup({
    // Creating the cart uses up the time that is left for anything after it.
    'POST /carts': () => new Promise((resolve) => setTimeout(() => resolve(cartJson()), 60)),
    'PATCH /carts/cart_abc': cartJson(),
  })
  try {
    const cart = await call('create_cart', {
      cart: { line_items: LINES, discounts: { codes: ['SAVE10'] } },
    })
    expect(cart).toMatchObject({ id: ID, messages: [{ code: 'unavailable' }] })
  } finally {
    spy.mockRestore()
  }
})
