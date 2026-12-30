import { describe, expect, it } from 'vitest'
import { readAmountCell, readQuantityCell } from './cell-input'

describe('readAmountCell', () => {
  it('refuses text instead of reading it as a cleared price (V-3901)', () => {
    expect(readAmountCell('abc', 'en')).toEqual({ ok: false, input: 'abc' })
    expect(readAmountCell(' 12abc ', 'en')).toEqual({ ok: false, input: '12abc' })
    expect(readAmountCell('n/a', 'de')).toEqual({ ok: false, input: 'n/a' })
  })

  it('reads a cleared cell as no price, which is how a price is removed', () => {
    expect(readAmountCell(null, 'en')).toEqual({ ok: true, value: null })
    expect(readAmountCell('', 'en')).toEqual({ ok: true, value: null })
    expect(readAmountCell('   ', 'en')).toEqual({ ok: true, value: null })
  })

  it('normalizes an amount from the merchant’s own number format', () => {
    expect(readAmountCell('38.99', 'en')).toEqual({ ok: true, value: '38.99' })
    expect(readAmountCell('$1,234.50', 'en')).toEqual({ ok: true, value: '1234.50' })
    expect(readAmountCell('1.234,50 €', 'de')).toEqual({ ok: true, value: '1234.50' })
    expect(readAmountCell('12,50 zł', 'pl', 'PLN')).toEqual({ ok: true, value: '12.50' })
  })

  it('refuses a mistyped amount instead of collapsing it into another one', () => {
    expect(readAmountCell('1,234,56', 'en')).toEqual({ ok: false, input: '1,234,56' })
  })
})

describe('readQuantityCell', () => {
  it('reads a whole number of 2 or more', () => {
    expect(readQuantityCell('10')).toEqual({ ok: true, value: '10' })
    expect(readQuantityCell(' 010 ')).toEqual({ ok: true, value: '10' })
    expect(readQuantityCell('1000000000000000000000')).toEqual({
      ok: true,
      value: '1000000000000000000000',
    })
  })

  it('reads a cleared cell as no quantity', () => {
    expect(readQuantityCell(null)).toEqual({ ok: true, value: '' })
    expect(readQuantityCell('')).toEqual({ ok: true, value: '' })
  })

  it('refuses text, fractions and the bottom rung', () => {
    expect(readQuantityCell('abc')).toEqual({ ok: false, input: 'abc' })
    expect(readQuantityCell('2.5')).toEqual({ ok: false, input: '2.5' })
    expect(readQuantityCell('-3')).toEqual({ ok: false, input: '-3' })
    expect(readQuantityCell('1')).toEqual({ ok: false, input: '1' })
    expect(readQuantityCell('0')).toEqual({ ok: false, input: '0' })
    expect(readQuantityCell('001')).toEqual({ ok: false, input: '001' })
  })
})
