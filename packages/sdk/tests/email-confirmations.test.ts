import { HttpResponse, http } from 'msw'
import { describe, expect, it } from 'vitest'
import { createTestClient, TEST_BASE_URL } from './helpers'
import { server } from './mocks/server'

const API_PREFIX = `${TEST_BASE_URL}/api/v3/store`

describe('emailConfirmations', () => {
  it('asks for the email again', async () => {
    let body: unknown
    server.use(
      http.post(`${API_PREFIX}/email_confirmations`, async ({ request }) => {
        body = await request.json()
        return HttpResponse.json({ message: 'Sent.' }, { status: 202 })
      }),
    )

    const result = await createTestClient().emailConfirmations.create({ email: 'test@example.com' })

    expect(result.message).toBe('Sent.')
    expect(body).toEqual({ email: 'test@example.com' })
  })

  it('confirms with the token from the email', async () => {
    let token: unknown
    server.use(
      http.patch(`${API_PREFIX}/email_confirmations/:token`, ({ params }) => {
        token = params.token
        return new HttpResponse(null, { status: 204 })
      }),
    )

    await createTestClient().emailConfirmations.confirm('abc=--def/1')

    expect(token).toBe('abc=--def/1')
  })
})
