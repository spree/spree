import type { Payment } from '@spree/admin-sdk'
import { describe, expect, it } from 'vitest'
import { paymentSourceLabel } from './payment-source'

const t = (key: string) => key
const method = { name: 'Stripe' } as Payment['payment_method']

function payment(source_type: Payment['source_type'], source: object | null) {
  return { source_type, source, payment_method: method } as Pick<
    Payment,
    'source' | 'source_type' | 'payment_method'
  >
}

describe('paymentSourceLabel', () => {
  it.each([
    ['visa', 'Visa •••• 4242'],
    ['master', 'Mastercard •••• 4242'],
    ['american_express', 'American Express •••• 4242'],
    ['Cartes Bancaires', 'Cartes Bancaires •••• 4242'],
  ])('names a %s card by its brand and last digits', (brand, label) => {
    expect(paymentSourceLabel(payment('credit_card', { brand, last4: '4242' }), t)).toBe(label)
  })

  it('names a card without a brand as a card', () => {
    expect(paymentSourceLabel(payment('credit_card', { brand: '', last4: '' }), t)).toBe(
      'admin.orders.detail.payments_table.card',
    )
  })

  it('names store credit', () => {
    expect(paymentSourceLabel(payment('store_credit', { id: 'credit_1' }), t)).toBe(
      'admin.orders.detail.payments_table.store_credit',
    )
  })

  it("names another way to pay by the source's own name", () => {
    const source = { type: 'klarna', display_name: 'Klarna' }
    expect(paymentSourceLabel(payment('payment_source', source), t)).toBe('Klarna')
  })

  it('names a plain source and an offline payment by the payment method', () => {
    const plain = { type: 'payment_source', display_name: 'Payment Source' }
    expect(paymentSourceLabel(payment('payment_source', plain), t)).toBe('Stripe')
    expect(paymentSourceLabel(payment(null, null), t)).toBe('Stripe')
  })
})
