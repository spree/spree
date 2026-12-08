import { describe, expect, it } from 'vitest'
import { getInitials } from './formatters'

describe('getInitials', () => {
  it('takes the first and last word', () => {
    expect(getInitials('Aleksandra Wiśniewska-Kowalczyk', '?')).toBe('AW')
  })

  it('skips a suffix after the last name', () => {
    expect(getInitials('Christopher Alexander Montgomery III', '?')).toBe('CM')
  })

  it('keeps a suffix-like second word, as in a store called "Acme MD"', () => {
    expect(getInitials('Acme MD', '?')).toBe('AM')
  })

  it('keeps an emoji whole instead of half a surrogate pair', () => {
    expect(getInitials('🦊 Fox', '?')).toBe('🦊F')
  })

  it('uppercases and falls back to the first character of the fallback', () => {
    expect(getInitials('dana', '?')).toBe('D')
    expect(getInitials('  ', 'ops@example.com')).toBe('O')
  })
})
