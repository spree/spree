import { createClient } from '@spree/sdk'
import { describe, expect, inject, it, vi } from 'vitest'
import { buildUcpProfile, createAgentToolsHandler } from '../../src'

const baseUrl = inject('baseUrl')
const client = createClient({ baseUrl, publishableKey: inject('serverSideKey'), retry: false })
const handler = createAgentToolsHandler({ client, getCallerAddress: () => '203.0.113.7' })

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
    expect(list.body.result.tools).toHaveLength(13)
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
    const refused = createAgentToolsHandler({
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
    } else {
      expect(profile).toBeNull()
    }
  })
})
