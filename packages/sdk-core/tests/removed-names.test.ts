import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { transformListParams } from '../src/params'
import { resetRemovedNameWarnings } from '../src/removed-names'
import { createRequestFn, type RequestOptions } from '../src/request'
import type { ListParams } from '../src/types'

// Names from the Spree 4 and 5 SDK and API v2. Older tutorials and coding
// agents still pass them, so each is rejected by the types and warns once.
describe('names Spree 6 replaced', () => {
  let warn: ReturnType<typeof vi.spyOn>

  beforeEach(() => {
    resetRemovedNameWarnings()
    warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
  })

  afterEach(() => {
    warn.mockRestore()
  })

  it('rejects the old list params in the types', () => {
    // @ts-expect-error per_page was replaced by limit
    const perPage: ListParams = { per_page: 12 }
    // @ts-expect-error includes was replaced by expand
    const includes: ListParams = { includes: 'images,default_variant' }
    // @ts-expect-error include was replaced by expand
    const include: ListParams = { include: 'images' }
    const current: ListParams = { limit: 12, expand: ['media'] }

    expect([perPage, includes, include, current]).toHaveLength(4)
  })

  it('rejects the old request options in the types', () => {
    // @ts-expect-error orderToken was replaced by spreeToken
    const orderToken: RequestOptions = { orderToken: 'abc' }
    // @ts-expect-error bearerToken was replaced by token
    const bearerToken: RequestOptions = { bearerToken: 'abc' }
    const current: RequestOptions = { spreeToken: 'abc', token: 'jwt' }

    expect([orderToken, bearerToken, current]).toHaveLength(3)
  })

  it('warns once, naming the replacement, when an old list param is passed anyway', () => {
    transformListParams({ per_page: 12, includes: 'images' })
    transformListParams({ per_page: 24 })

    expect(warn).toHaveBeenCalledTimes(2)
    expect(warn).toHaveBeenCalledWith(expect.stringContaining('`per_page` is not a list param'))
    expect(warn).toHaveBeenCalledWith(expect.stringContaining('Use `limit`.'))
    expect(warn).toHaveBeenCalledWith(expect.stringContaining('Use `expand`'))
  })

  it('stays quiet for current list params and for filters', () => {
    transformListParams({ limit: 12, expand: ['media'], name_cont: 'shirt', q: { per_page_eq: 1 } })
    transformListParams({ constructor: 'a filter that shares a name with an Object member' })

    expect(warn).not.toHaveBeenCalled()
  })

  it('warns once when an old request option is passed anyway', async () => {
    const fetchFn = vi.fn().mockImplementation(
      async () =>
        new Response(JSON.stringify({ id: 'cart_1' }), {
          status: 200,
          headers: { 'Content-Type': 'application/json' },
        }),
    )
    const request = createRequestFn(
      { baseUrl: 'https://api.test.com', fetchFn, retryConfig: false },
      '/api/v3/store',
      { headerName: 'x-spree-api-key', headerValue: 'pk_test' },
    )
    const legacyOptions = { orderToken: 'abc' } as unknown as RequestOptions

    await request('GET', '/carts/cart_1', legacyOptions)
    await request('GET', '/carts/cart_1', legacyOptions)
    // An option that shares a name with an Object member is not an old option.
    await request('GET', '/carts/cart_1', { constructor: 'abc' } as unknown as RequestOptions)

    expect(warn).toHaveBeenCalledTimes(1)
    expect(warn).toHaveBeenCalledWith(
      expect.stringContaining('The guest cart token is `spreeToken`.'),
    )
    expect(fetchFn.mock.calls[0][1].headers).not.toHaveProperty('x-spree-token')
  })
})
