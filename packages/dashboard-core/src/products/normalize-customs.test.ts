import { describe, expect, it } from 'vitest'
import { normalizeCustomsDescription, normalizeHsCode } from './normalize-customs'

describe('normalizeHsCode', () => {
  it('keeps a plain code unchanged', () => {
    expect(normalizeHsCode('640411')).toBe('640411')
  })

  it('strips separators a broker spreadsheet would carry', () => {
    expect(normalizeHsCode('6404.11')).toBe('640411')
    expect(normalizeHsCode('6404 11')).toBe('640411')
    expect(normalizeHsCode('6404-11-00')).toBe('64041100')
  })

  it('keeps letters so the server can reject them', () => {
    expect(normalizeHsCode('ABCDEF')).toBe('ABCDEF')
    expect(normalizeHsCode('6404.A1')).toBe('6404A1')
    expect(normalizeHsCode('ÉÀÜ')).toBe('ÉÀÜ')
  })

  it('strips any separator, not just dots, spaces and hyphens', () => {
    expect(normalizeHsCode('6404/11')).toBe('640411')
    expect(normalizeHsCode('6404\u00a011')).toBe('640411')
    expect(normalizeHsCode('6404\u201311')).toBe('640411')
  })

  it('collapses an empty or separator-only value to null', () => {
    expect(normalizeHsCode('')).toBeNull()
    expect(normalizeHsCode('   ')).toBeNull()
    expect(normalizeHsCode('..')).toBeNull()
    expect(normalizeHsCode(null)).toBeNull()
    expect(normalizeHsCode(undefined)).toBeNull()
  })

  it('does not pad or truncate — the server owns length validation', () => {
    expect(normalizeHsCode('123')).toBe('123')
  })
})

describe('normalizeCustomsDescription', () => {
  it('trims surrounding whitespace', () => {
    expect(normalizeCustomsDescription('  Leather footwear  ')).toBe('Leather footwear')
  })

  it('collapses a blank value to null so clearing the field clears it', () => {
    expect(normalizeCustomsDescription('')).toBeNull()
    expect(normalizeCustomsDescription('   ')).toBeNull()
    expect(normalizeCustomsDescription(null)).toBeNull()
    expect(normalizeCustomsDescription(undefined)).toBeNull()
  })
})
