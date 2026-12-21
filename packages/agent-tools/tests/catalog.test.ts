import { describe, expect, it } from 'vitest'
import { apiError, type Call, callTool, handlerFor, page, productJson, stubApi } from './support'

const ENVELOPE = (name: string, status = 'success') => ({
  version: '2026-08-25',
  status,
  capabilities: { [name]: [{ version: '2026-08-25' }] },
})
const SEARCH = 'dev.ucp.shopping.catalog.search'
const LOOKUP = 'dev.ucp.shopping.catalog.lookup'

describe('search_catalog', () => {
  it('searches the Store API and answers UCP products', async () => {
    let seen: Call | undefined
    const { client } = stubApi({
      'GET /products': (call: Call) => {
        seen = call
        return page([productJson()], { count: 42, next: 2 })
      },
    })

    const result = await callTool(handlerFor(client), 'search_catalog', {
      catalog: {
        query: 'linen',
        filters: { categories: ['ctg_shirts'], options: ['optval_blue'], in_stock: true },
        pagination: { limit: 5 },
        context: { address_country: 'DE', language: 'de', currency: 'EUR' },
      },
    })

    expect(seen?.query.get('q[search]')).toBe('linen')
    expect(seen?.query.getAll('q[in_categories][]')).toEqual(['ctg_shirts'])
    expect(seen?.query.getAll('q[with_option_value_ids][]')).toEqual(['optval_blue'])
    expect(seen?.query.get('q[in_stock]')).toBe('true')
    expect(seen?.query.get('limit')).toBe('5')
    expect(seen?.query.get('page')).toBe('1')
    expect(seen?.query.get('expand')).toBe(
      'variants,default_variant,option_types,option_values,categories',
    )
    expect(seen?.headers.get('x-spree-country')).toBe('DE')
    expect(seen?.headers.get('x-spree-locale')).toBe('de')
    // The market decides the currency.
    expect(seen?.headers.has('x-spree-currency')).toBe(false)

    const answer = result.result?.structuredContent
    expect(answer?.ucp).toEqual(ENVELOPE(SEARCH))
    expect(answer?.pagination).toEqual({ has_next_page: true, cursor: '2', total_count: 42 })
    expect(JSON.parse(result.text!)).toEqual(answer)

    const [product] = answer?.products ?? []
    expect(product).toMatchObject({
      id: 'prod_1',
      handle: 'linen-shirt',
      title: 'Linen Shirt',
      description: { plain: 'A shirt.', html: '<p>A shirt.</p>' },
      url: 'https://shop.example.test/products/linen-shirt',
      categories: [{ value: 'ctg_shirts' }],
      price_range: {
        min: { amount: 2500, currency: 'USD' },
        max: { amount: 3000, currency: 'USD' },
      },
      list_price_range: {
        min: { amount: 4000, currency: 'USD' },
        max: { amount: 4000, currency: 'USD' },
      },
      media: [{ type: 'image', url: 'https://cdn.example.test/shirt.jpg' }],
      options: [
        {
          name: 'Color',
          values: [
            { id: 'optval_blue', label: 'Blue' },
            { id: 'optval_red', label: 'Red' },
          ],
        },
        { name: 'Size', values: [{ id: 'optval_s', label: 'S' }] },
      ],
      tags: ['summer'],
    })
    // The buy box's variant leads.
    expect(product.variants.map((variant: { id: string }) => variant.id)).toEqual([
      'variant_red',
      'variant_blue',
    ])
    expect(product.variants[0]).toEqual({
      id: 'variant_red',
      sku: 'SKU-variant_red',
      title: 'Linen Shirt — Color: Red, Size: S',
      description: { plain: 'Color: Red, Size: S' },
      price: { amount: 3000, currency: 'USD' },
      availability: { available: true, status: 'backorder' },
      options: [
        { name: 'Color', label: 'Red', id: 'optval_red' },
        { name: 'Size', label: 'S', id: 'optval_s' },
      ],
    })
  })

  it('filters by price in the market currency', async () => {
    let seen: Call | undefined
    const { client } = stubApi({
      'GET /markets/resolve': { id: 'mkt_eu', currency: 'EUR' },
      'GET /products': (call: Call) => {
        seen = call
        return page([])
      },
    })

    const result = await callTool(handlerFor(client), 'search_catalog', {
      catalog: {
        filters: { price: { min: 2500, max: '10000' } },
        context: { address_country: 'DE' },
      },
    })

    expect(result.result?.structuredContent?.messages).toBeUndefined()
    expect(seen?.query.get('q[price_gte]')).toBe('25.00')
    expect(seen?.query.get('q[price_lte]')).toBe('100.00')
  })

  it('leaves out a price filter in another currency, and says why', async () => {
    let seen: Call | undefined
    const { client } = stubApi({
      'GET /markets': page([{ id: 'mkt_us', currency: 'USD', default: true }]),
      'GET /products': (call: Call) => {
        seen = call
        return page([])
      },
    })

    const result = await callTool(handlerFor(client), 'search_catalog', {
      catalog: { filters: { price: { max: 5000 } }, context: { currency: 'eur' } },
    })

    expect(seen?.query.has('q[price_lte]')).toBe(false)
    expect(result.result?.structuredContent?.messages).toEqual([
      {
        type: 'info',
        code: 'filter_not_applied',
        path: '$.catalog.filters.price',
        content: 'Prices here are in USD, not EUR, so the price filter was not applied.',
      },
    ])
  })

  it("refuses a price filter when the shopper's market cannot be read", async () => {
    const { client, calls } = stubApi({
      'GET /markets/resolve': apiError(502, 'http_error', 'Bad gateway'),
      'GET /markets': page([{ id: 'mkt_us', currency: 'USD', default: true }]),
    })

    const result = await callTool(handlerFor(client), 'search_catalog', {
      catalog: { filters: { price: { min: 2500 } }, context: { address_country: 'JP' } },
    })

    expect(result.result?.structuredContent?.ucp.status).toBe('error')
    expect(calls.some((call) => call.path === '/products')).toBe(false)
  })

  it('refuses a price that is not whole minor units', async () => {
    const { client } = stubApi({
      'GET /markets': page([{ id: 'mkt_us', currency: 'USD', default: true }]),
    })

    const result = await callTool(handlerFor(client), 'search_catalog', {
      catalog: { filters: { price: { min: 25.5 } } },
    })

    expect(result.result?.structuredContent).toEqual({
      ucp: ENVELOPE(SEARCH, 'error'),
      messages: [
        {
          type: 'error',
          code: 'invalid',
          content: 'price.min and price.max are whole numbers in minor units, e.g. 2500 for 25.00.',
          severity: 'recoverable',
          path: '$.catalog.filters.price',
        },
      ],
    })
  })

  it('refuses a price filter when the store sells in no market', async () => {
    const { client } = stubApi({ 'GET /markets': page([]) })

    const result = await callTool(handlerFor(client), 'search_catalog', {
      catalog: { filters: { price: { min: 100 } } },
    })

    expect(result.result?.structuredContent?.messages[0]).toMatchObject({
      code: 'unsupported',
      severity: 'unrecoverable',
    })
  })

  it('reads the cursor as a page and clamps it', async () => {
    const pages: string[] = []
    const { client } = stubApi({
      'GET /products': (call: Call) => {
        pages.push(call.query.get('page')!)
        return page([], { next: 10001 })
      },
    })
    const handler = handlerFor(client)

    const result = await callTool(handler, 'search_catalog', {
      catalog: { pagination: { cursor: '3' } },
    })
    await callTool(handler, 'search_catalog', { catalog: { pagination: { cursor: '99999' } } })
    await callTool(handler, 'search_catalog', { catalog: { pagination: { cursor: 'abc' } } })

    expect(pages).toEqual(['3', '10000', '1'])
    expect(result.result?.structuredContent?.pagination).toEqual({
      has_next_page: false,
      total_count: 0,
    })
  })

  it('refuses a catalog that is not an object', async () => {
    const { client } = stubApi()
    const result = await callTool(handlerFor(client), 'search_catalog', { catalog: 'shirts' })

    expect(result.result?.isError).toBe(true)
    expect(result.text).toBe("catalog must be an object, as this tool's input schema describes.")
  })

  it('answers a Store API refusal as a UCP error', async () => {
    const { client } = stubApi({
      'GET /products': apiError(400, 'invalid_request', 'undefined method for nil'),
    })
    const result = await callTool(handlerFor(client), 'search_catalog', { catalog: {} })

    expect(result.result?.structuredContent?.messages[0]).toMatchObject({
      code: 'invalid_request',
      severity: 'recoverable',
      content: expect.stringContaining('could not read these arguments'),
    })
  })
})

describe('lookup_catalog', () => {
  it('answers each id with the variants it matched', async () => {
    const { client, calls } = stubApi({
      'GET /products/variant_blue': productJson(),
      'GET /products/linen-shirt': productJson(),
      'GET /products/prod_gone': apiError(404, 'record_not_found', 'Not found'),
    })

    const result = await callTool(handlerFor(client), 'lookup_catalog', {
      catalog: { ids: ['variant_blue', 'linen-shirt', 'prod_gone', 'variant_blue'] },
    })
    const answer = result.result?.structuredContent

    expect(calls.filter((call) => call.path.startsWith('/products'))).toHaveLength(3)
    expect(answer?.ucp).toEqual(ENVELOPE(LOOKUP))
    expect(answer?.products).toHaveLength(1)
    expect(
      answer?.products[0].variants.map((variant: { id: string; inputs: unknown }) => [
        variant.id,
        variant.inputs,
      ]),
    ).toEqual([
      ['variant_red', [{ id: 'linen-shirt', match: 'featured' }]],
      ['variant_blue', [{ id: 'variant_blue', match: 'exact' }]],
    ])
    expect(answer?.messages).toEqual([{ type: 'info', code: 'not_found', content: 'prod_gone' }])
  })

  it('refuses no ids or more than ten', async () => {
    const { client } = stubApi()
    const handler = handlerFor(client)

    for (const ids of [[], Array.from({ length: 11 }, (_, index) => `prod_${index}`)]) {
      const result = await callTool(handler, 'lookup_catalog', { catalog: { ids } })
      expect(result.result?.structuredContent?.messages[0]).toEqual({
        type: 'error',
        code: 'invalid',
        content: 'Send between 1 and 10 ids.',
        severity: 'recoverable',
        path: '$.catalog.ids',
      })
    }
  })

  it('escapes an id into one path segment', async () => {
    const { client, calls } = stubApi()
    await callTool(handlerFor(client), 'lookup_catalog', {
      catalog: { ids: ['../admin/orders', '..', 'a.b'] },
    })

    const paths = calls.filter((call) => call.path !== '/store').map((call) => call.path)
    expect(paths).toEqual(['/products/%2E%2E%2Fadmin%2Forders', '/products/a%2Eb'])
  })
})

describe('get_product', () => {
  it('reads one product, the named variant first', async () => {
    const { client } = stubApi({ 'GET /products/variant_blue': productJson() })

    const result = await callTool(handlerFor(client), 'get_product', {
      catalog: { id: 'variant_blue' },
    })
    const answer = result.result?.structuredContent

    expect(answer?.ucp).toEqual(ENVELOPE(LOOKUP))
    expect(answer?.product.variants.map((variant: { id: string }) => variant.id)).toEqual([
      'variant_blue',
      'variant_red',
    ])
  })

  it('puts the variants with the chosen options first', async () => {
    const { client } = stubApi({
      'GET /products/prod_1': productJson({
        buy_box_variant_id: null,
        default_variant_id: 'variant_blue',
      }),
    })

    const result = await callTool(handlerFor(client), 'get_product', {
      catalog: { id: 'prod_1', selected: [{ name: 'Color', label: 'Red' }] },
    })

    expect(
      result.result?.structuredContent?.product.variants.map(
        (variant: { id: string }) => variant.id,
      ),
    ).toEqual(['variant_red', 'variant_blue'])
  })

  it('stands in the default variant for a product without option variants', async () => {
    const { client } = stubApi({
      'GET /products/prod_1': productJson({ variants: [], option_types: [], option_values: [] }),
    })

    const result = await callTool(handlerFor(client), 'get_product', { catalog: { id: 'prod_1' } })
    const variants = result.result?.structuredContent?.product.variants

    expect(variants).toHaveLength(1)
    expect(variants[0]).toMatchObject({
      id: 'variant_master',
      title: 'Linen Shirt',
      description: { plain: 'Linen Shirt' },
    })
  })

  it('answers not_found for a missing product', async () => {
    const { client } = stubApi()
    const result = await callTool(handlerFor(client), 'get_product', { catalog: { id: 'prod_x' } })

    expect(result.result?.structuredContent).toEqual({
      ucp: ENVELOPE(LOOKUP, 'error'),
      messages: [
        {
          type: 'error',
          code: 'not_found',
          content: 'Nothing with this id is for sale here.',
          severity: 'unrecoverable',
        },
      ],
    })
  })

  it('answers not_found for an id that is not a string', async () => {
    const { client } = stubApi()
    const result = await callTool(handlerFor(client), 'get_product', { catalog: { id: 7 } })

    expect(result.result?.structuredContent?.messages[0]).toMatchObject({
      code: 'not_found',
      content: 'Send the id of a product to read.',
      path: '$.catalog.id',
    })
  })
})
