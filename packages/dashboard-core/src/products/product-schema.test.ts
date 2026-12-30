import { describe, expect, it } from 'vitest'
import {
  isPlaceholderDefaultVariant,
  newProductFormDefaults,
  productFormSchema,
  type VariantFormValues,
  variantFormSchema,
} from './product-schema'

describe('productFormSchema status', () => {
  it('accepts a status an extension added, so the form still saves', () => {
    expect(productFormSchema.shape.status.safeParse('pending_compliance').success).toBe(true)
  })
})

describe('variantFormSchema cost_price', () => {
  const costPrice = variantFormSchema.shape.cost_price

  it('accepts a blank cost or one with up to four decimals', () => {
    for (const value of [null, '', '12', '12.5', '0.1234']) {
      expect(costPrice.safeParse(value).success).toBe(true)
    }
  })

  // The server refuses these, and the refusal would abort the whole product save.
  it('refuses text and more than four decimals', () => {
    for (const value of ['abc', '1.23456', '-5']) {
      expect(costPrice.safeParse(value).success).toBe(false)
    }
  })
})

describe('isPlaceholderDefaultVariant cost', () => {
  const blank = newProductFormDefaults().variants?.[0] as VariantFormValues

  it('keeps a row whose cost or cost currency was set', () => {
    expect(isPlaceholderDefaultVariant(blank)).toBe(true)
    expect(isPlaceholderDefaultVariant({ ...blank, cost_price: '3.10' })).toBe(false)
    expect(isPlaceholderDefaultVariant({ ...blank, cost_currency: 'EUR' })).toBe(false)
  })
})
