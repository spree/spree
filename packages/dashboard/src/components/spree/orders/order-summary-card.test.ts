import { describe, expect, it } from 'vitest'
import { otherAdjustments } from './order-summary-card'

describe('otherAdjustments', () => {
  it('leaves out a promotion, which has its own row', () => {
    // Subtotal 100, a promotion of -10, total 90.
    expect(
      otherAdjustments({
        discount_total: '-10.00',
        adjustment_total: '-10.00',
        additional_tax_total: '0.00',
      }),
    ).toBe('0.00')
  })

  it('leaves out added tax, which has its own row too', () => {
    // Subtotal 100, a promotion of -10, tax of 7.20 on top, total 97.20.
    expect(
      otherAdjustments({
        discount_total: '-10.00',
        adjustment_total: '-2.80',
        additional_tax_total: '7.20',
      }),
    ).toBe('0.00')
  })

  it('keeps what has no row of its own: a manual discount and a fee', () => {
    // A promotion of -10, a manual discount of -5, a fee of 3 and tax of 7.20.
    expect(
      otherAdjustments({
        discount_total: '-10.00',
        adjustment_total: '-4.80',
        additional_tax_total: '7.20',
      }),
    ).toBe('-2.00')
  })

  it('reads a missing amount as nothing', () => {
    expect(
      otherAdjustments({
        discount_total: null,
        adjustment_total: null,
        additional_tax_total: null,
      }),
    ).toBe('0')
  })
})
