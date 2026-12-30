import { describe, expect, it } from 'vitest'
import { cardExpired } from './customer-payment-methods-card'

describe('cardExpired', () => {
  const now = new Date(2026, 11, 5) // 5 December 2026

  it('keeps a card good through the last day of its expiry month', () => {
    expect(cardExpired({ month: 12, year: 2026 }, now)).toBe(false)
  })

  it('treats a card from an earlier month as expired', () => {
    expect(cardExpired({ month: 11, year: 2026 }, now)).toBe(true)
    expect(cardExpired({ month: 12, year: 2025 }, now)).toBe(true)
  })

  it('keeps a card expiring next year', () => {
    expect(cardExpired({ month: 1, year: 2027 }, now)).toBe(false)
  })
})
