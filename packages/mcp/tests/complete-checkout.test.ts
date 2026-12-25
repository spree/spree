import { beforeEach, describe, expect, it, vi } from 'vitest'
import { defaultStoreTools } from '../src/store'
import { guardedFetch } from '../src/store/guarded-fetch'
import {
  apiError,
  callTool,
  HANDLER,
  handlerFor,
  OFFERED_HANDLER,
  STORE_RECORD,
  stubApi,
} from './support'

vi.mock('../src/store/guarded-fetch', () => ({ guardedFetch: vi.fn() }))
const fetched = vi.mocked(guardedFetch)
beforeEach(() => {
  fetched.mockReset()
})

const ID = 'cart_abc.secretToken123'
const STORE = { ...STORE_RECORD, storefront_url: 'https://shop.example.test' }
const LINK = 'https://shop.example.test/resume/cart_abc'
const CREDENTIAL = 'tok_very_secret'
const INSTRUMENT = {
  id: 'instrument_1',
  handler_id: HANDLER.id,
  type: 'card',
  credential: { type: 'example_token', token: CREDENTIAL },
}
const METHODS = [
  { id: 'pm_check', agent_payment_handlers: [] },
  { id: 'pm_1', agent_payment_handlers: [HANDLER] },
]
const LINE = { id: 'li_1', variant_id: 'variant_1', quantity: 1, name: 'Shirt', price: '50.00' }

const cartJson = (overrides: Record<string, unknown> = {}) => ({
  id: 'cart_abc',
  token: 'secretToken123',
  email: 'buyer@example.test',
  currency: 'USD',
  item_total: '50.00',
  total: '50.00',
  amount_due: '50.00',
  items: [LINE],
  requirements: [{ step: 'payment', code: 'payment_required', message: 'Add a payment' }],
  warnings: [],
  payment_methods: METHODS,
  sign_in_required: false,
  payment_in_progress: false,
  ...overrides,
})
const ORDER = {
  ...cartJson(),
  id: 'or_1',
  number: 'R1001',
  completed_at: '2026-12-20T10:00:00Z',
}

const CART = 'GET /carts/cart_abc'
const PAY = 'POST /carts/cart_abc/payment_sessions'
const SETTLE = 'PATCH /carts/cart_abc/payment_sessions/ps_1/complete'
const PLACE = 'POST /carts/cart_abc/complete'
const session = (status: string) => ({ id: 'ps_1', status, external_data: {} })
const PAID = {
  [PAY]: session('pending'),
  [SETTLE]: session('completed'),
  [PLACE]: ORDER,
}

function setup(
  routes: Record<string, unknown> = {},
  options: Parameters<typeof handlerFor>[1] = {},
) {
  const api = stubApi({
    'GET /store': STORE,
    'GET /policies': { data: [], meta: {} },
    [CART]: cartJson(),
    ...routes,
  })
  const handler = handlerFor(api.client, {
    checkoutPath: ({ id }) => `/resume/${id}`,
    orderPath: ({ id }) => `/orders/${id}`,
    ...options,
  })
  const call = (name: string, args: Record<string, unknown>) => callTool(handler, name, args)
  return {
    ...api,
    call,
    read: async (meta?: object) =>
      (await call('get_checkout', { id: ID, ...(meta ? { meta } : {}) })).result
        ?.structuredContent as Record<string, any>,
    complete: async ({
      key = 'agent-key',
      instruments = [INSTRUMENT] as unknown,
      meta = {},
    } = {}) => {
      const response = await call('complete_checkout', {
        id: ID,
        meta: { 'idempotency-key': key, ...meta },
        checkout: instruments ? { payment: { instruments } } : {},
      })
      expect(response.status).toBe(200)
      expect(response.text).not.toContain(CREDENTIAL)
      return response.result?.structuredContent as Record<string, any>
    },
    asked: () =>
      api.calls
        .filter(({ path }) => path !== '/store' && path !== '/policies')
        .map(({ method, path }) => `${method} ${path}`),
  }
}

function agentDeclares(payment_handlers: unknown) {
  fetched.mockResolvedValue({
    ok: true,
    status: 200,
    body: JSON.stringify({ ucp: { payment_handlers } }),
  } as Awaited<ReturnType<typeof guardedFetch>>)
}
let agents = 0
/** A new address each time: profiles are kept for a minute. */
const agentMeta = () => ({ 'ucp-agent': { profile: `https://agent-${++agents}.example/ucp` } })

describe('the status of a checkout with nothing missing', () => {
  it('is ready_for_complete, with the ways to pay', async () => {
    const checkout = await setup().read()

    expect(checkout).toMatchObject({ status: 'ready_for_complete', continue_url: LINK })
    expect(checkout).not.toHaveProperty('messages')
    expect(checkout.ucp.payment_handlers).toEqual({ [HANDLER.name]: [OFFERED_HANDLER] })
    expect(fetched).not.toHaveBeenCalled()
  })

  it('is ready_for_complete without a web checkout too', async () => {
    const checkout = await setup({}, { checkoutPath: undefined }).read()

    expect(checkout.status).toBe('ready_for_complete')
  })

  it('needs no handler when nothing is left to pay', async () => {
    const free = cartJson({ amount_due: '0.0', payment_methods: [] })

    expect((await setup({ [CART]: free }).read()).status).toBe('ready_for_complete')
  })

  it.each([{}, { amount_due: '0.00' }])(
    'is handed to the buyer when the host leaves complete_checkout out',
    async (due) => {
      const tools = defaultStoreTools.filter(({ name }) => name !== 'complete_checkout')
      const checkout = await setup({ [CART]: cartJson(due) }, { tools }).read()

      expect(checkout).toMatchObject({
        status: 'requires_escalation',
        continue_url: LINK,
        messages: [{ code: 'buyer_handoff' }],
      })
      expect(checkout.ucp.payment_handlers).toEqual({})
    },
  )

  it.each([undefined, () => LINK])(
    'sends a buyer who must sign in to the store, when it has a checkout',
    async (page) => {
      const cart = cartJson({ sign_in_required: true })
      const options = { checkoutPath: page && (() => '/resume/cart_abc') }
      const checkout = await setup({ [CART]: cart }, options).read()

      expect(checkout).toMatchObject(
        page
          ? {
              status: 'requires_escalation',
              messages: [{ code: 'identity_required', severity: 'requires_buyer_input' }],
            }
          : { status: 'incomplete', messages: [{ code: 'checkout_unavailable' }] },
      )
    },
  )

  it('is complete_in_progress while a payment waits for its order', async () => {
    const cart = cartJson({ payment_in_progress: true })

    expect(await setup({ [CART]: cart }).read()).toMatchObject({
      status: 'complete_in_progress',
      messages: [{ type: 'info', code: 'payment_in_progress' }],
    })
  })
})

describe('the ways to pay an agent is offered', () => {
  it('are the ones its profile declares too', async () => {
    agentDeclares({
      'com.other.payments': [{ id: 'other' }],
      [HANDLER.name]: [{ id: 'theirs', available_instruments: [{ type: 'card' }] }],
    })
    const checkout = await setup().read(agentMeta())

    expect(checkout.status).toBe('ready_for_complete')
    expect(checkout.ucp.payment_handlers).toEqual({
      [HANDLER.name]: [{ ...OFFERED_HANDLER, available_instruments: [{ type: 'card' }] }],
    })
  })

  it('keep every instrument for an agent that limits none', async () => {
    agentDeclares({ [HANDLER.name]: [{ id: 'theirs' }] })
    const checkout = await setup().read(agentMeta())

    expect(checkout.ucp.payment_handlers).toEqual({ [HANDLER.name]: [OFFERED_HANDLER] })
  })

  it.each([
    ['another handler', () => agentDeclares({ 'com.other.payments': [{ id: 'other' }] })],
    [
      'another instrument',
      () =>
        agentDeclares({ [HANDLER.name]: [{ id: 'x', available_instruments: [{ type: 'iou' }] }] }),
    ],
    ['a profile that declares no way to pay', () => agentDeclares(undefined)],
    [
      'a profile that cannot be read',
      () => fetched.mockResolvedValue({ ok: false } as Awaited<ReturnType<typeof guardedFetch>>),
    ],
  ])('are none for %s, which gets the checkout link', async (_name, arrange) => {
    arrange()
    const checkout = await setup().read(agentMeta())

    expect(checkout).toMatchObject({
      status: 'requires_escalation',
      continue_url: LINK,
      messages: [{ code: 'buyer_handoff' }],
    })
    expect(checkout.ucp.payment_handlers).toEqual({})
  })

  it('cost no fetch when the store offers none', async () => {
    await setup({ [CART]: cartJson({ payment_methods: [] }) }).read(agentMeta())

    expect(fetched).not.toHaveBeenCalled()
  })
})

describe('complete_checkout', () => {
  it('pays, places the order and answers it', async () => {
    const { complete, calls, asked } = setup(PAID)
    const checkout = await complete()

    expect(checkout).toMatchObject({
      id: ID,
      status: 'completed',
      order: { id: ID, label: 'R1001', permalink_url: 'https://shop.example.test/orders/cart_abc' },
    })
    expect(asked()).toEqual([CART, PAY, SETTLE, PLACE])
    expect(calls.find(({ path }) => path.endsWith('/payment_sessions'))?.body).toEqual({
      payment_method_id: 'pm_1',
      amount: '50.00',
      external_data: { agent_instrument: INSTRUMENT },
    })
    for (const { headers } of calls.slice(1)) {
      expect(headers.get('x-spree-token')).toBe('secretToken123')
    }
  })

  it('gives only the charge a key, the same again for a repeated attempt', async () => {
    const { complete, calls } = setup(PAID)
    const keys = () =>
      calls.splice(0).flatMap(({ headers }) => headers.get('idempotency-key') ?? [])
    await complete()
    const first = keys()
    await complete()
    const repeated = keys()
    await complete({ key: 'another-key' })

    expect(first).toHaveLength(1)
    expect(repeated).toEqual(first)
    expect(keys().some((key) => first.includes(key))).toBe(false)
    expect(first.join()).not.toContain('agent-key')
  })

  it('takes no instrument when nothing is left to pay', async () => {
    const { complete, asked } = setup({ [CART]: cartJson({ amount_due: '0.00' }), [PLACE]: ORDER })

    expect((await complete({ instruments: null })).status).toBe('completed')
    expect(asked()).toEqual([CART, PLACE])
  })

  it('answers the order for a checkout that is already completed', async () => {
    const { complete, asked } = setup({
      [CART]: apiError(404, 'record_not_found', 'Cart not found'),
      'GET /orders/cart_abc': ORDER,
    })

    expect(await complete()).toMatchObject({ status: 'completed', order: { label: 'R1001' } })
    expect(asked()).toEqual([CART, 'GET /orders/cart_abc'])
  })

  it('waits for a purchase whose orders are not all placed', async () => {
    const group = { ...ORDER, orders: [ORDER, { ...ORDER, completed_at: null }] }

    expect((await setup({ ...PAID, [PLACE]: group }).complete()).status).toBe(
      'complete_in_progress',
    )
  })

  it('needs an idempotency key', async () => {
    const { call, asked } = setup(PAID)
    const { result } = await call('complete_checkout', { id: ID, meta: {}, checkout: {} })

    expect(result?.structuredContent?.messages[0]).toMatchObject({
      code: 'invalid',
      severity: 'recoverable',
    })
    expect(asked()).toEqual([])
  })

  it('charges nothing while something is missing', async () => {
    const requirements = [{ code: 'email_required', message: 'Email is required' }]
    const { complete, asked } = setup({ ...PAID, [CART]: cartJson({ requirements }) })

    expect(await complete()).toMatchObject({
      status: 'incomplete',
      messages: [{ code: 'email_required' }],
    })
    expect(asked()).toEqual([CART])
  })

  it('charges nothing when reading the cart just took a line off it', async () => {
    const warnings = [{ code: 'line_item_removed', message: 'Hat sold out', line_item_id: 'li_2' }]
    const { complete, asked } = setup({ ...PAID, [CART]: cartJson({ warnings }) })

    expect(await complete()).toMatchObject({
      status: 'ready_for_complete',
      messages: [{ type: 'warning', code: 'line_item_removed' }],
    })
    expect(asked()).toEqual([CART])
  })

  it.each([
    ['no instrument', [], ''],
    ['two instruments', [INSTRUMENT, INSTRUMENT], ''],
    ['an unknown handler', [{ ...INSTRUMENT, handler_id: 'other' }], '[0].handler_id'],
    ['a type the handler does not take', [{ ...INSTRUMENT, type: 'iou' }], '[0].type'],
    ['no credential', [{ ...INSTRUMENT, credential: CREDENTIAL }], '[0].credential'],
  ])('charges nothing for %s', async (_name, instruments, path) => {
    const { complete, asked } = setup(PAID)

    expect(await complete({ instruments })).toMatchObject({
      status: 'incomplete',
      messages: [
        {
          code: 'payment_failed',
          severity: 'recoverable',
          path: `$.payment.instruments${path}`,
        },
      ],
    })
    expect(asked()).toEqual([CART])
  })

  it('refuses an instrument the agent did not declare', async () => {
    agentDeclares({ [HANDLER.name]: [{ id: 'x', available_instruments: [{ type: 'wallet' }] }] })
    const { complete, asked } = setup(PAID)

    expect((await complete({ meta: agentMeta() })).messages[0].path).toBe(
      '$.payment.instruments[0].type',
    )
    expect(asked()).toEqual([CART])
  })

  it.each([
    ['at once', { [PAY]: session('failed') }, 2],
    ['once it is settled', { [PAY]: session('pending'), [SETTLE]: session('failed') }, 3],
    ['with its session canceled', { [PAY]: session('pending'), [SETTLE]: session('canceled') }, 3],
  ])('lets the agent pay again after a payment declined %s', async (_name, routes, count) => {
    const { complete, asked } = setup(routes)

    expect(await complete()).toMatchObject({
      status: 'incomplete',
      continue_url: LINK,
      messages: [{ code: 'payment_failed', severity: 'recoverable' }],
    })
    expect(asked()).toHaveLength(count)
  })

  it("passes on the store's reason for refusing the instrument", async () => {
    const refusal = apiError(422, 'validation_error', 'The token has expired')

    expect(await setup({ [PAY]: refusal }).complete()).toMatchObject({
      status: 'incomplete',
      messages: [{ code: 'payment_failed', content: 'The token has expired' }],
    })
  })

  it('sends the buyer to the store for a payment that needs them', async () => {
    const routes = { [PAY]: session('pending'), [SETTLE]: session('pending') }

    expect(await setup(routes).complete()).toMatchObject({
      status: 'requires_escalation',
      continue_url: LINK,
      messages: [{ code: 'payment_action_required', severity: 'requires_buyer_input' }],
    })
    expect(await setup(routes, { checkoutPath: undefined }).complete()).toMatchObject({
      status: 'incomplete',
      messages: [{ code: 'payment_failed', severity: 'recoverable' }],
    })
  })

  const down = () => apiError(500, 'internal', 'Down')
  const lost = () => {
    throw new TypeError('fetch failed')
  }
  it.each([
    ['the charge gets no answer', { [PAY]: lost }],
    ['the store breaks down while charging', { [PAY]: down }],
    [
      'another attempt holds the cart',
      { [PAY]: () => apiError(409, 'completion_in_progress', 'Busy') },
    ],
    [
      'another request holds the cart too long',
      { [PAY]: () => apiError(409, 'cart_already_updated', 'Busy') },
    ],
    [
      'the same call is still running',
      { [PAY]: () => apiError(409, 'idempotency_key_in_progress', 'Busy') },
    ],
    [
      'the provider already has an earlier payment for the cart',
      {
        [PAY]: () => because('gateway_error', 'payment_in_progress')(),
      },
    ],
    ['the provider has not settled it', { [SETTLE]: session('processing') }],
    ['settling it fails', { [SETTLE]: down }],
    ['settling it is refused', { [SETTLE]: () => apiError(422, 'gateway_error', 'No') }],
    ['settling it is rate limited', { [SETTLE]: () => apiError(429, 'rate_limited', 'Slow') }],
    ['placing the order gets no answer', { [PLACE]: lost }],
    [
      'the order cannot be placed yet',
      { [PLACE]: () => apiError(422, 'cart_cannot_complete', 'Sold out') },
    ],
    ['placing the order is rate limited', { [PLACE]: () => apiError(429, 'rate_limited', 'Slow') }],
  ])('never says nothing was charged when %s', async (_name, routes) => {
    expect(await setup({ ...PAID, ...routes }).complete()).toMatchObject({
      status: 'complete_in_progress',
      messages: [{ code: 'payment_in_progress' }],
    })
  })

  it('goes on with a payment in progress when the same call is repeated', async () => {
    const { complete } = setup({ ...PAID, [CART]: cartJson({ payment_in_progress: true }) })

    expect((await complete()).status).toBe('completed')
  })

  it.each([
    [
      'the order cannot be placed yet',
      '0.00',
      { [PLACE]: () => apiError(422, 'cart_cannot_complete', 'Sold out') },
    ],
    [
      'the key was used for something else',
      '50.00',
      { [PAY]: () => apiError(422, 'idempotency_key_reused', 'Used') },
    ],
  ])('stays in progress for a payment already taken when %s', async (_name, due, routes) => {
    const cart = cartJson({ payment_in_progress: true, amount_due: due })

    expect(await setup({ ...PAID, ...routes, [CART]: cart }).complete()).toMatchObject({
      status: 'complete_in_progress',
      messages: [{ code: 'payment_in_progress' }],
    })
  })

  it.each([
    ['still holds the cart', true, 'complete_in_progress'],
    ['was the one declined', false, 'incomplete'],
  ])('reads the cart again after a decline when its payment %s', async (_name, held, status) => {
    let reads = 0
    const { complete, asked } = setup({
      [CART]: () => cartJson({ payment_in_progress: reads++ === 0 || held }),
      [PAY]: session('failed'),
    })

    expect((await complete()).status).toBe(status)
    expect(asked()).toEqual([CART, PAY, CART])
  })

  it('leaves the checkout as it is for an update sent meanwhile', async () => {
    const { call, asked } = setup({
      [CART]: cartJson({ payment_in_progress: true }),
      'PATCH /carts/cart_abc': apiError(409, 'completion_in_progress', 'Being completed'),
    })
    const { result } = await call('update_checkout', { id: ID, checkout: { line_items: [] } })

    expect(result?.structuredContent).toMatchObject({
      status: 'complete_in_progress',
      line_items: [{ id: 'li_1' }],
      messages: [
        { code: 'payment_in_progress' },
        { code: 'completion_in_progress', severity: 'recoverable' },
      ],
    })
    expect(asked()).toHaveLength(2)
  })

  const because = (code: string, reason: string) => () =>
    Response.json(
      { error: { code, message: 'Refused', details: { code: reason } } },
      { status: 422 },
    )

  it('waits for another attempt to place an order with nothing to pay', async () => {
    const { complete } = setup({
      [CART]: cartJson({ amount_due: '0.00' }),
      [PLACE]: because('cart_cannot_complete', 'completion_in_progress'),
    })

    expect((await complete({ instruments: null })).status).toBe('complete_in_progress')
  })

  it.each([
    ['placing', { [PLACE]: () => apiError(422, 'payment_returned', 'Returned') }],
    ['settling', { [SETTLE]: because('processing_error', 'payment_returned') }],
  ])('says when %s returns the payment', async (_name, routes) => {
    expect(await setup({ ...PAID, ...routes }).complete()).toMatchObject({
      status: 'incomplete',
      messages: [{ code: 'payment_failed', content: expect.stringContaining('returned') }],
    })
  })

  it('sends the buyer to the store when it still has to give the payment back', async () => {
    const { complete } = setup({
      ...PAID,
      [SETTLE]: because('processing_error', 'payment_return_pending'),
    })

    expect(await complete()).toMatchObject({
      status: 'requires_escalation',
      messages: [
        { code: 'payment_return_pending', content: 'Refused', severity: 'requires_buyer_review' },
      ],
    })
  })

  it('answers the changed checkout when placing it found a new total', async () => {
    let reads = 0
    const { complete } = setup({
      [CART]: () =>
        reads++
          ? cartJson({ amount_due: '10.00', total: '60.00', payment_methods: [] })
          : cartJson({ amount_due: '0.00' }),
      [PLACE]: apiError(422, 'cart_changed', 'Changed'),
    })
    const checkout = await complete({ instruments: null })

    expect(checkout).toMatchObject({ status: 'incomplete', messages: [{ code: 'cart_changed' }] })
    expect(checkout.totals).toContainEqual(expect.objectContaining({ type: 'total', amount: 6000 }))
    expect(checkout.ucp.payment_handlers).toEqual({})
  })

  it('passes on why a checkout with nothing to pay cannot be placed', async () => {
    const { complete } = setup({
      [CART]: cartJson({ amount_due: '0.00' }),
      [PLACE]: apiError(422, 'cart_cannot_complete', 'Sold out'),
    })

    expect(await complete({ instruments: null })).toMatchObject({
      status: 'incomplete',
      messages: [{ code: 'cart_cannot_complete', content: 'Sold out' }],
    })
  })

  it('hands back a rate limit met before anything was charged', async () => {
    const limited = apiError(429, 'rate_limit_exceeded', 'Slow down', { 'Retry-After': '20' })
    const { call } = setup({ [PAY]: limited })
    const response = await call('complete_checkout', {
      id: ID,
      meta: { 'idempotency-key': 'key' },
      checkout: { payment: { instruments: [INSTRUMENT] } },
    })

    expect(response.status).toBe(429)
  })
})
