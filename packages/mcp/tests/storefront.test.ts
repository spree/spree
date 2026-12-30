import { describe, expect, it } from 'vitest'
import { apiError, type Call, callTool, handlerFor, page, STORE_RECORD, stubApi } from './support'

function recording(reply: unknown) {
  const seen: Call[] = []
  const route = (call: Call) => {
    seen.push(call)
    return reply
  }
  return { seen, route }
}

describe('get_product_filters', () => {
  it('merges the query over the filters', async () => {
    const { seen, route } = recording({ filters: [], sort_options: [] })
    const { client } = stubApi({ 'GET /products/filters': route })

    const result = await callTool(handlerFor(client), 'get_product_filters', {
      query: 'shirt',
      category_id: 'ctg_1',
      filters: { search: 'ignored', price_gte: '20' },
      currency: 'EUR',
    })

    expect(seen[0].query.get('q[search]')).toBe('shirt')
    expect(seen[0].query.get('q[price_gte]')).toBe('20')
    expect(seen[0].query.get('category_id')).toBe('ctg_1')
    expect(seen[0].headers.get('x-spree-currency')).toBe('EUR')
    expect(result.result?.structuredContent).toEqual({ filters: [], sort_options: [] })
  })

  it('keeps the search in the filters when no query is given', async () => {
    const { seen, route } = recording({ filters: [], sort_options: [] })
    const { client } = stubApi({ 'GET /products/filters': route })

    await callTool(handlerFor(client), 'get_product_filters', {
      filters: { search: 'shirt', price_gte: '20' },
    })

    expect(seen[0].query.get('q[search]')).toBe('shirt')
    expect(seen[0].query.get('q[price_gte]')).toBe('20')
  })
})

describe('list_categories', () => {
  it('answers a page with what the store counted', async () => {
    const { seen, route } = recording(
      page([{ id: 'ctg_1' }, { id: 'ctg_2' }], { count: 30, pages: 15, next: 2 }),
    )
    const { client } = stubApi({ 'GET /categories': route })

    const result = await callTool(handlerFor(client), 'list_categories', {
      filters: { depth_eq: 0 },
      sort: 'name',
      expand: ['children'],
      limit: 500,
      page: 0,
      locale: 'de',
    })

    expect(seen[0].query.get('q[depth_eq]')).toBe('0')
    expect(seen[0].query.get('sort')).toBe('name')
    expect(seen[0].query.get('expand')).toBe('children')
    expect(seen[0].query.get('limit')).toBe('100')
    expect(seen[0].query.get('page')).toBe('1')
    expect(seen[0].headers.get('x-spree-locale')).toBe('de')
    expect(result.result?.structuredContent).toEqual({
      total: 30,
      count: 2,
      page: 1,
      pages: 15,
      next_page: 2,
      records: [{ id: 'ctg_1' }, { id: 'ctg_2' }],
    })
  })

  it('leaves out a next page past the last one a page can reach', async () => {
    const { client } = stubApi({ 'GET /categories': page([], { next: 10001 }) })
    const result = await callTool(handlerFor(client), 'list_categories', {})

    expect(result.result?.structuredContent).not.toHaveProperty('next_page')
  })

  it('names the filters argument when it is not an object', async () => {
    const { client } = stubApi()
    const result = await callTool(handlerFor(client), 'list_categories', { filters: 'depth=0' })

    expect(result.result?.isError).toBe(true)
    expect(result.text).toBe("filters must be an object, as this tool's input schema describes.")
  })

  it('answers an unreadable argument in words a model can act on', async () => {
    const { client } = stubApi({
      'GET /categories': apiError(400, 'invalid_request', 'NoMethodError'),
    })
    const result = await callTool(handlerFor(client), 'list_categories', { sort: 'nonsense' })

    expect(result.text).toBe(
      "The store could not read these arguments. Check filters and sort against this tool's description and try again.",
    )
  })
})

describe('get_category', () => {
  it('reads one category by permalink, as one path segment', async () => {
    const { seen, route } = recording({ id: 'ctg_1', permalink: 'clothing/shirts' })
    const { client } = stubApi({ 'GET /categories/clothing/shirts': route })

    const result = await callTool(handlerFor(client), 'get_category', {
      id: 'clothing/shirts',
      expand: ['children', 'ancestors'],
    })

    expect(seen[0].path).toBe('/categories/clothing%2Fshirts')
    expect(seen[0].query.get('expand')).toBe('children,ancestors')
    expect(result.result?.structuredContent).toEqual({
      id: 'ctg_1',
      permalink: 'clothing/shirts',
      next_step:
        'List this category\'s products with search_catalog, filters.categories: ["ctg_1"].',
    })
  })

  it('answers a missing category as a tool error', async () => {
    const { client } = stubApi()
    const result = await callTool(handlerFor(client), 'get_category', { id: 'ctg_x' })

    expect(result.result?.isError).toBe(true)
  })
})

describe('list_collections', () => {
  it('lists collections', async () => {
    const { seen, route } = recording(page([{ id: 'coll_1' }]))
    const { client } = stubApi({ 'GET /collections': route })

    const result = await callTool(handlerFor(client), 'list_collections', {
      filters: { permalink_cont: 'sale' },
    })

    expect(seen[0].query.get('q[permalink_cont]')).toBe('sale')
    expect(seen[0].query.get('limit')).toBe('10')
    expect(result.result?.structuredContent?.records).toEqual([{ id: 'coll_1' }])
  })
})

describe('get_collection', () => {
  it('reads one collection', async () => {
    const { client } = stubApi({ 'GET /collections/sale': { id: 'coll_1', permalink: 'sale' } })
    const result = await callTool(handlerFor(client), 'get_collection', { id: 'sale' })

    expect(result.result?.structuredContent).toEqual({
      id: 'coll_1',
      permalink: 'sale',
      next_step:
        'List this collection\'s products with search_catalog, filters.collection: "coll_1".',
    })
  })

  it('reads the collection alone, leaving its products to search_catalog', async () => {
    const { client, calls } = stubApi({ 'GET /collections/sale': { id: 'coll_1' } })
    await callTool(handlerFor(client), 'get_collection', { id: 'sale' })

    expect(calls.map((call) => call.path)).toEqual(['/store', '/collections/sale'])
  })
})

describe('get_product_filters sort orders', () => {
  it('answers the sort orders and the default sort the Store API lists', async () => {
    const sortOptions = [
      { id: '-available_on', label: null },
      { id: 'best_selling', label: null },
    ]
    const { client } = stubApi({
      'GET /products/filters': { filters: [], sort_options: sortOptions, default_sort: 'manual' },
    })

    const result = await callTool(handlerFor(client), 'get_product_filters', {})

    expect(result.result?.structuredContent).toMatchObject({
      sort_options: sortOptions,
      default_sort: 'manual',
    })
  })
})

describe('get_store', () => {
  it("reads the store's details, without what it says about the key", async () => {
    const { client } = stubApi()
    const result = await callTool(handlerFor(client), 'get_store', { locale: 'fr' })

    const { server_side_key: _, ...details } = STORE_RECORD
    expect(result.result?.structuredContent).toEqual(details)
  })
})

describe('list_policies', () => {
  it('lists policies, a hundred by default', async () => {
    const { seen, route } = recording(page([{ id: 'pol_1' }]))
    const { client } = stubApi({ 'GET /policies': route })

    const result = await callTool(handlerFor(client), 'list_policies', { page: 2 })

    expect(seen[0].query.get('limit')).toBe('100')
    expect(seen[0].query.get('page')).toBe('2')
    expect(result.result?.structuredContent?.records).toEqual([{ id: 'pol_1' }])
  })
})

describe('get_policy', () => {
  it('reads one policy by slug', async () => {
    const { client } = stubApi({ 'GET /policies/return-policy': { id: 'pol_1', body: 'Returns.' } })
    const result = await callTool(handlerFor(client), 'get_policy', { id: 'return-policy' })

    expect(result.result?.structuredContent).toEqual({ id: 'pol_1', body: 'Returns.' })
  })
})

describe('list_markets', () => {
  it('lists markets', async () => {
    const markets = [{ id: 'mkt_1', currency: 'USD', default: true }]
    const { client } = stubApi({ 'GET /markets': page(markets) })
    const result = await callTool(handlerFor(client), 'list_markets', {})

    expect(result.result?.structuredContent).toMatchObject({ total: 1, count: 1, records: markets })
  })
})

describe('list_delivery_methods', () => {
  it('lists delivery methods of one kind, a hundred by default', async () => {
    const { seen, route } = recording(page([{ id: 'dm_1' }]))
    const { client } = stubApi({ 'GET /delivery_methods': route })

    const result = await callTool(handlerFor(client), 'list_delivery_methods', {
      fulfillment_type: 'pickup',
    })

    expect(seen[0].query.get('fulfillment_type')).toBe('pickup')
    expect(seen[0].query.get('limit')).toBe('100')
    expect(result.result?.structuredContent?.records).toEqual([{ id: 'dm_1' }])
  })
})
