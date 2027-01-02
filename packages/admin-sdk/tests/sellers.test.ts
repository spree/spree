import { HttpResponse, http } from 'msw'
import { describe, expect, it } from 'vitest'
import { API_PREFIX, createTestClient } from './helpers'
import { server } from './mocks/server'

describe('sellers', () => {
  describe('settle', () => {
    function captureSettle() {
      const seen: { body: string; idempotencyKey: string | null } = {
        body: '',
        idempotencyKey: null,
      }
      server.use(
        http.post(`${API_PREFIX}/sellers/sel_abc/payouts`, async ({ request }) => {
          seen.body = await request.text()
          seen.idempotencyKey = request.headers.get('Idempotency-Key')
          return HttpResponse.json({ data: [] }, { status: 201 })
        }),
      )
      return seen
    }

    it('sends the payout provider the operator confirmed', async () => {
      const seen = captureSettle()

      await createTestClient().sellers.settle(
        'sel_abc',
        { payout_provider: 'system' },
        { idempotencyKey: 'key-1' },
      )

      expect(JSON.parse(seen.body)).toEqual({ payout_provider: 'system' })
      expect(seen.idempotencyKey).toBe('key-1')
    })

    it('still takes request options in place of params', async () => {
      const seen = captureSettle()

      await createTestClient().sellers.settle('sel_abc', { idempotencyKey: 'key-2' })

      expect(seen.body).toBe('')
      expect(seen.idempotencyKey).toBe('key-2')
    })
  })
})
