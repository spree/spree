import { describe, expect, it } from 'vitest'
import { serveUcpOrder } from '../src/store'

const LINE = {
  id: 'li_1',
  variant_id: 'variant_1',
  name: 'Linen shirt',
  options_text: 'Size: M',
  quantity: 2,
  price: '19.99',
  total: '39.98',
  thumbnail_url: null,
}

const ORDER = {
  currency: 'USD',
  item_total: '39.98',
  discount_total: '0.00',
  delivery_total: '5.00',
  additional_tax_total: '0.00',
  fee_total: '0.00',
  total: '44.98',
  fulfillment_status: 'fulfilled',
  items: [LINE],
  manual_discounts: [],
  fulfillments: [
    {
      id: 'ful_1',
      status: 'fulfilled',
      fulfillment_type: 'shipping',
      tracking: '1Z999',
      tracking_url: 'https://carrier.example/1Z999',
      fulfilled_at: '2026-12-21T10:00:00Z',
      delivered_at: null,
      items: [{ item_id: 'li_1', quantity: 2 }],
    },
  ],
}

function post(body: unknown, init: RequestInit = {}) {
  return serveUcpOrder(
    new Request('https://shop.example.test/mcp/orders', {
      method: 'POST',
      body: typeof body === 'string' ? body : JSON.stringify(body),
      ...init,
    }),
  )
}

describe('serveUcpOrder', () => {
  it('answers the order as a UCP order, under the id and link it was sent', async () => {
    const response = await post({
      id: 'cart_abc',
      permalink_url: 'https://shop.example.test',
      order: ORDER,
    })

    expect(response.status).toBe(200)
    expect(await response.json()).toEqual({
      ucp: {
        version: '2026-08-25',
        status: 'success',
        capabilities: { 'dev.ucp.shopping.order': [{ version: '2026-08-25' }] },
      },
      id: 'cart_abc',
      checkout_id: 'cart_abc',
      permalink_url: 'https://shop.example.test',
      line_items: [
        {
          id: 'li_1',
          item: { id: 'variant_1', title: 'Linen shirt — Size: M', price: 1999 },
          quantity: { total: 2, fulfilled: 2 },
          totals: [
            { type: 'subtotal', amount: 3998 },
            { type: 'total', amount: 3998 },
          ],
          status: 'fulfilled',
        },
      ],
      fulfillment: {
        events: [
          {
            id: 'ful_1',
            type: 'shipped',
            occurred_at: '2026-12-21T10:00:00.000Z',
            line_items: [{ id: 'li_1', quantity: 2 }],
            tracking_number: '1Z999',
            tracking_url: 'https://carrier.example/1Z999',
          },
        ],
      },
      currency: 'USD',
      totals: [
        { type: 'subtotal', amount: 3998 },
        { type: 'fulfillment', amount: 500 },
        { type: 'total', amount: 4498 },
      ],
    })
  })

  it('answers a purchase divided between sellers as one order', async () => {
    const { items, fulfillments, manual_discounts, fulfillment_status, ...totals } = ORDER
    const response = await post({
      id: 'cart_abc',
      permalink_url: 'https://shop.example.test',
      order: { ...totals, orders: [ORDER, { ...ORDER, items: [{ ...LINE, id: 'li_2' }] }] },
    })

    const order = await response.json()
    expect(order.line_items.map((line: { id: string }) => line.id)).toEqual(['li_1', 'li_2'])
    expect(order.totals).toContainEqual({ type: 'total', amount: 4498 })
  })

  it('takes POST only', async () => {
    const response = await serveUcpOrder(new Request('https://shop.example.test/mcp/orders'))

    expect(response.status).toBe(405)
    expect(response.headers.get('allow')).toBe('POST')
  })

  it.each([
    ['not json'],
    ['[]'],
    [{ id: 'cart_abc', permalink_url: 'https://shop.example.test' }],
    [{ id: 1, permalink_url: 'https://shop.example.test', order: ORDER }],
    [{ id: 'cart_abc', order: ORDER }],
    [
      {
        id: 'cart_abc',
        permalink_url: 'https://shop.example.test',
        order: { ...ORDER, items: [{ ...LINE, name: { toString: 0 } }] },
      },
    ],
  ])('refuses %j', async (body) => {
    expect((await post(body)).status).toBe(400)
  })

  it('refuses a body too large to be an order', async () => {
    expect((await post('x'.repeat(1_048_577))).status).toBe(413)
  })
})
