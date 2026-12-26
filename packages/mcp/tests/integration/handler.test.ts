import { createClient } from '@spree/sdk'
import { describe, expect, inject, it, vi } from 'vitest'
import { buildUcpProfile, createStoreMcpHandler } from '../../src/store'

const baseUrl = inject('baseUrl')
const client = createClient({ baseUrl, publishableKey: inject('serverSideKey'), retry: false })
const handler = createStoreMcpHandler({ client, getCallerAddress: () => '203.0.113.7' })

let id = 1
async function rpc(method: string, params: unknown = {}) {
  const response = await handler(
    new Request('https://shop.example.test/mcp', {
      method: 'POST',
      headers: {
        'content-type': 'application/json',
        accept: 'application/json, text/event-stream',
      },
      body: JSON.stringify({ jsonrpc: '2.0', id: id++, method, params }),
    }),
  )
  return { status: response.status, body: await response.json() }
}

async function tool(name: string, args: Record<string, unknown> = {}) {
  const { status, body } = await rpc('tools/call', { name, arguments: args })
  expect(status).toBe(200)
  return body.result
}

describe('against the Store API', () => {
  it('initializes and lists the tools', async () => {
    const init = await rpc('initialize', {
      protocolVersion: '2025-06-18',
      capabilities: {},
      clientInfo: { name: 'integration', version: '1' },
    })
    expect(init.body.result.serverInfo.name).toBe('spree-store')

    const list = await rpc('tools/list')
    expect(list.body.result.tools).toHaveLength(22)
  })

  it('searches the catalog and reads a product', async () => {
    const search = await tool('search_catalog', { catalog: { pagination: { limit: 3 } } })
    expect(search.isError).toBe(false)
    expect(search.structuredContent.ucp.status).toBe('success')

    const [product] = search.structuredContent.products
    expect(product.id).toMatch(/^prod_/)
    expect(product.variants.length).toBeGreaterThan(0)
    expect(Number.isInteger(product.variants[0].price.amount)).toBe(true)

    const read = await tool('get_product', { catalog: { id: product.handle } })
    expect(read.structuredContent.product.id).toBe(product.id)

    const lookup = await tool('lookup_catalog', {
      catalog: { ids: [product.variants[0].id, 'prod_missing'] },
    })
    expect(lookup.structuredContent.products[0].variants[0].inputs).toEqual([
      { id: product.variants[0].id, match: 'exact' },
    ])
    expect(lookup.structuredContent.messages).toEqual([
      { type: 'info', code: 'not_found', content: 'prod_missing' },
    ])
  })

  it('fills a cart, hands its checkout over and cancels it', async () => {
    const search = await tool('search_catalog', {
      catalog: { filters: { in_stock: true }, pagination: { limit: 5 } },
    })
    const [first, second] = search.structuredContent.products.map(
      (product: { variants: Array<{ id: string }> }) => product.variants[0].id,
    )

    const created = (
      await tool('create_cart', { cart: { line_items: [{ item: { id: first }, quantity: 2 }] } })
    ).structuredContent
    expect(created.ucp.status).toBe('success')
    expect(created.id).toMatch(/^cart_[A-Za-z0-9]+\./)
    expect(created.line_items).toMatchObject([{ item: { id: first }, quantity: 2 }])
    const { id } = created

    const checkout = (await tool('create_checkout', { checkout: { cart_id: id } }))
      .structuredContent
    expect(checkout).toMatchObject({ id, totals: created.totals })
    expect(['requires_escalation', 'incomplete']).toContain(checkout.status)

    const updated = (
      await tool('update_checkout', {
        id,
        checkout: { line_items: [{ item: { id: second }, quantity: 1 }] },
      })
    ).structuredContent
    expect(updated.line_items).toMatchObject([{ item: { id: second }, quantity: 1 }])
    const rows = updated.totals as Array<{ type: string; amount: number }>
    const total = rows.find((row) => row.type === 'total')?.amount
    const parts = rows.filter((row) => row.type !== 'total')
    expect(parts.reduce((sum, row) => sum + row.amount, 0)).toBe(total)

    expect((await tool('get_order', { id })).structuredContent.messages[0].code).toBe('not_found')
    const [cartId] = id.split('.')
    const guessed = (await tool('get_cart', { id: `${cartId}.guessed` })).structuredContent
    expect(guessed.messages[0].code).toBe('not_found')

    const canceled = (
      await tool('cancel_checkout', { meta: { 'idempotency-key': crypto.randomUUID() }, id })
    ).structuredContent
    expect(canceled.status).toBe('canceled')
    expect((await tool('get_checkout', { id })).structuredContent.messages[0].code).toBe(
      'not_found',
    )
  })

  it('takes the buyer, an address and a delivery option, until only paying is left', async () => {
    const search = await tool('search_catalog', {
      catalog: { filters: { in_stock: true }, pagination: { limit: 1 } },
    })
    const line_items = [
      { item: { id: search.structuredContent.products[0].variants[0].id }, quantity: 1 },
    ]
    const started = (await tool('create_checkout', { checkout: { line_items } })).structuredContent
    const { id } = started
    const save = async (details: Record<string, unknown>) =>
      (await tool('update_checkout', { id, checkout: { line_items, ...details } }))
        .structuredContent
    const destination = {
      street_address: '350 Fifth Avenue',
      address_locality: 'New York',
      address_region: 'New York',
      postal_code: '10118',
      address_country: 'US',
    }
    const ship = (method: Record<string, unknown>) => ({
      fulfillment: { methods: [{ type: 'shipping', ...method }] },
    })

    const nameless = await save(ship({ destinations: [destination] }))
    expect(nameless.ucp.status).toBe('error')
    expect(nameless.messages[0].path).toMatch(/^\$\.fulfillment\.methods\[0\]\.destinations\[0\]/)

    const buyer = {
      email: 'ada@example.com',
      first_name: 'Ada',
      last_name: 'Lovelace',
      phone_number: '+12125550100',
    }
    const addressed = await save({
      buyer,
      discounts: { codes: ['NO-SUCH-CODE'] },
      ...ship({ destinations: [destination] }),
    })
    expect(addressed.ucp.status).toBe('success')
    expect(addressed.buyer).toEqual(buyer)
    const [method] = addressed.fulfillment.methods
    expect(method.destinations[0]).toMatchObject({
      street_address: '350 Fifth Avenue',
      address_region: 'NY',
    })
    expect(addressed.messages).toContainEqual(
      expect.objectContaining({ code: 'discount_code_invalid', path: '$.discounts.codes[0]' }),
    )

    const moved = await save(
      ship({ destinations: [{ ...destination, street_address: '20 W 34th Street' }] }),
    )
    expect(moved.buyer).toEqual(buyer)
    const [group] = moved.fulfillment.methods[0].groups
    const option = group.options.at(-1)
    const chosen = await save(ship({ groups: [{ id: group.id, selected_option_id: option.id }] }))
    expect(chosen.ucp.status).toBe('success')
    const [saved] = chosen.fulfillment.methods[0].groups
    const selected = saved.options.find(
      (candidate: { id: string }) => candidate.id === saved.selected_option_id,
    )
    expect(selected.title).toBe(option.title)
    expect(chosen.buyer).toEqual(buyer)
    // The store has no checkout page here, so the only thing left to say is that.
    expect(chosen.messages.map((message: { code: string }) => message.code)).toEqual([
      'checkout_unavailable',
    ])

    const stale = await save(
      ship({ groups: [{ id: 'ful_missing', selected_option_id: option.id }] }),
    )
    expect(stale.messages[0].path).toBe('$.fulfillment.methods[0].groups')
    await tool('cancel_checkout', { meta: { 'idempotency-key': crypto.randomUUID() }, id })
  })

  it('names a variant the store does not have', async () => {
    const answer = await tool('create_cart', {
      cart: { line_items: [{ item: { id: 'variant_missing' }, quantity: 1 }] },
    })
    expect(answer.structuredContent.messages[0].code).toBe('item_unavailable')
  })

  it('answers the Spree-named reads', async () => {
    for (const name of [
      'list_categories',
      'list_collections',
      'list_policies',
      'list_markets',
      'list_delivery_methods',
    ]) {
      const result = await tool(name)
      expect(result.isError, name).toBe(false)
      expect(result.structuredContent).toHaveProperty('records')
    }

    const store = await tool('get_store')
    expect(store.structuredContent.name).toEqual(expect.any(String))
    expect(store.structuredContent).not.toHaveProperty('server_side_key')

    const filters = await tool('get_product_filters', { query: 'shirt' })
    expect(filters.isError).toBe(false)
  })

  it('answers 502 for a key that is not server-side', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {})
    const browser = createClient({ baseUrl, publishableKey: inject('browserKey'), retry: false })
    const refused = createStoreMcpHandler({
      client: browser,
      getCallerAddress: () => '203.0.113.7',
    })

    const response = await refused(
      new Request('https://shop.example.test/mcp', {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/list' }),
      }),
    )
    expect(response.status).toBe(502)
    expect(await buildUcpProfile({ client: browser })).toBeNull()
  })

  it('builds the UCP profile from the store record', async () => {
    const store = await client.store.get()
    const profile = await buildUcpProfile({ client })

    if (store.storefront_url) {
      expect(profile?.ucp.services['dev.ucp.shopping'][0].endpoint).toBe(
        `${store.storefront_url.replace(/\/+$/, '')}/mcp`,
      )
      expect(profile?.keys).toEqual([store.signing_jwk])
      expect(store.signing_jwk).not.toHaveProperty('d')
    } else {
      expect(profile).toBeNull()
    }
  })
})
