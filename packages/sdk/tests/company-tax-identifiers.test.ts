import { HttpResponse, http } from 'msw'
import { beforeAll, describe, expect, it } from 'vitest'
import type { Client } from '../src'
import { createTestClient, TEST_BASE_URL } from './helpers'
import { server } from './mocks/server'

const PATH = `${TEST_BASE_URL}/api/v3/store/companies/comp_1`
const number = { id: 'txid_1', kind: 'eu_vat', value: 'DE123456789' }

describe('companies.taxIdentifiers', () => {
  let client: Client
  beforeAll(() => {
    client = createTestClient()
  })

  it('sets a number by kind', async () => {
    let body: unknown
    server.use(
      http.put(`${PATH}/tax_identifier`, async ({ request }) => {
        body = await request.json()
        return HttpResponse.json(number, { status: 201 })
      }),
    )

    const params = { kind: 'eu_vat', value: 'DE123456789' }
    const result = await client.companies.taxIdentifiers.set('comp_1', params, { token: 'jwt' })

    expect(body).toEqual(params)
    expect(result.value).toBe('DE123456789')
  })

  it('names the kind to read and remove', async () => {
    const kinds: (string | null)[] = []
    const record = ({ request }: { request: Request }) => {
      kinds.push(new URL(request.url).searchParams.get('kind'))
      return request.method === 'DELETE'
        ? new HttpResponse(null, { status: 204 })
        : HttpResponse.json(number)
    }
    server.use(
      http.get(`${PATH}/tax_identifier`, record),
      http.delete(`${PATH}/tax_identifier`, record),
    )

    await client.companies.taxIdentifiers.get('comp_1', 'eu_vat', { token: 'jwt' })
    await client.companies.taxIdentifiers.delete('comp_1', 'eu_vat', { token: 'jwt' })

    expect(kinds).toEqual(['eu_vat', 'eu_vat'])
  })
})
