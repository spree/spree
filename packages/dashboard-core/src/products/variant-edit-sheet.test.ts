import { describe, expect, it } from 'vitest'
import { decimalMark } from './variant-edit-sheet'

describe('decimalMark', () => {
  // Read from plain numbers, so a currency without decimals (yen) does not
  // take the locale's decimal comma away from a fractional unit cost.
  it("gives the locale's own decimal mark", () => {
    expect(decimalMark('en')).toBe('.')
    expect(decimalMark('de')).toBe(',')
  })
})
