import { HttpResponse, http } from 'msw'
import { beforeAll, describe, expect, it } from 'vitest'
import type { Client } from '../src'
import { createTestClient, TEST_BASE_URL } from './helpers'
import { server } from './mocks/server'

const PATH = `${TEST_BASE_URL}/api/v3/store/companies/comp_1/tax_exemption_certificates`

describe('companies.taxExemptionCertificates', () => {
  let client: Client
  beforeAll(() => {
    client = createTestClient()
  })

  it('uploads a document and sends it with the certificate', async () => {
    let stored = false
    let sent: unknown
    server.use(
      http.post(`${PATH}/upload`, () =>
        HttpResponse.json(
          {
            signed_id: 'signed-1',
            upload: { method: 'PUT', url: 'https://storage.test/file', headers: {} },
          },
          { status: 201 },
        ),
      ),
      http.put('https://storage.test/file', () => {
        stored = true
        return new HttpResponse(null, { status: 200 })
      }),
      http.post(PATH, async ({ request }) => {
        sent = await request.json()
        return HttpResponse.json({ id: 'cert_1', status: 'pending' }, { status: 201 })
      }),
    )

    const file = new File(['%PDF-1.4'], 'certificate.pdf', { type: 'application/pdf' })
    const options = { token: 'jwt' }
    const { signed_id } = await client.companies.taxExemptionCertificates.upload(
      'comp_1',
      file,
      {},
      options,
    )
    const params = {
      certificate_number: 'TX-1',
      tax_exemption_reason_id: 'txr_1',
      document_signed_id: signed_id,
    }
    const certificate = await client.companies.taxExemptionCertificates.create(
      'comp_1',
      params,
      options,
    )

    expect(stored).toBe(true)
    expect(sent).toEqual({ ...params, document_signed_id: 'signed-1' })
    expect(certificate.status).toBe('pending')
  })

  it('withdraws one', async () => {
    server.use(http.delete(`${PATH}/cert_1`, () => new HttpResponse(null, { status: 204 })))

    await expect(
      client.companies.taxExemptionCertificates.withdraw('comp_1', 'cert_1', { token: 'jwt' }),
    ).resolves.toBeUndefined()
  })
})
