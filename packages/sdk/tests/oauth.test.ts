import { HttpResponse, http } from 'msw'
import { describe, expect, it } from 'vitest'
import { createTestClient, TEST_BASE_URL } from './helpers'
import { server } from './mocks/server'

const API_PREFIX = `${TEST_BASE_URL}/api/v3/store`
const options = { token: 'customer-jwt' }

const request = {
  client_id: 'https://agent.example/client.json',
  redirect_uri: 'https://agent.example/callback',
  response_type: 'code',
  scope: 'dev.ucp.shopping.order:read dev.ucp.shopping.cart:manage',
  resource: 'https://shop.example/mcp',
}

describe('oauth', () => {
  it.each([
    ['authorization', 'get'],
    ['deny', 'delete'],
  ] as const)('%s passes the request on unchanged, as the customer', async (method, verb) => {
    let query: Record<string, string> = {}
    let authorization: string | null = null
    server.use(
      http[verb](`${API_PREFIX}/oauth/authorize`, ({ request: received }) => {
        query = Object.fromEntries(new URL(received.url).searchParams)
        authorization = received.headers.get('authorization')
        return HttpResponse.json({ redirect_uri: request.redirect_uri })
      }),
    )

    const result = await createTestClient().oauth[method](request, options)

    expect(result.redirect_uri).toBe(request.redirect_uri)
    expect(query).toEqual(request)
    expect(authorization).toBe('Bearer customer-jwt')
  })

  it('approves with the request in the body', async () => {
    let body: unknown
    server.use(
      http.post(`${API_PREFIX}/oauth/authorize`, async ({ request: received }) => {
        body = await received.json()
        return HttpResponse.json({ redirect_uri: 'https://agent.example/callback?code=abc' })
      }),
    )

    const result = await createTestClient().oauth.approve(request, options)

    expect(result.redirect_uri).toContain('code=abc')
    expect(body).toEqual(request)
  })
})

describe('customer.oauthGrants', () => {
  it('lists the connected applications and disconnects one', async () => {
    const grant = {
      id: 'oauthtok_UkLWZg9DAJ',
      client_name: 'agent.example: Shopping Agent',
      client_id: request.client_id,
      scopes: ['dev.ucp.shopping.order:read'],
      created_at: '2026-12-25T10:00:00.000Z',
    }
    let deleted: string | undefined
    server.use(
      http.get(`${API_PREFIX}/customers/me/oauth_grants`, () =>
        HttpResponse.json({ data: [grant], meta: { page: 1, limit: 25, count: 1, pages: 1 } }),
      ),
      http.delete(`${API_PREFIX}/customers/me/oauth_grants/:id`, ({ params }) => {
        deleted = params.id as string
        return new HttpResponse(null, { status: 204 })
      }),
    )

    const client = createTestClient()
    const { data } = await client.customer.oauthGrants.list({}, options)
    await client.customer.oauthGrants.delete(data[0].id, options)

    expect(deleted).toBe(grant.id)
  })
})
