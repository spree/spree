import { describe, expect, it } from 'vitest'
import { createTestClient } from './helpers'

describe('agentPaymentMethods', () => {
  it('lists the payment methods agents can pay with, without a cart', async () => {
    const result = await createTestClient().agentPaymentMethods.list()

    expect(result.data[0].agent_payment_handlers[0].instruments).toEqual([{ type: 'card' }])
  })
})
