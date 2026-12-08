import { describe, expect, it } from 'vitest'
import type { Product } from '../src'
import * as sdk from '../src'

// The code lists and money helpers live in @spree/core; clients import them
// from the SDK, so the SDK has to keep offering every one of them.
describe('@spree/core exports', () => {
  it.each([
    'CountryCode',
    'CurrencyCode',
    'DimensionUnit',
    'LocaleCode',
    'WeightUnit',
    'compareMoney',
    'decimalPlaces',
    'formatMoney',
    'getCustomField',
    'isDecimalString',
    'isZeroMoney',
    'multiplyMoney',
    'negateMoney',
    'subtractMoney',
    'sumMoney',
  ])('offers %s', (name) => {
    expect(sdk).toHaveProperty(name)
  })

  it('reads a custom field off a Store API record', () => {
    const product: Pick<Product, 'custom_fields'> = {
      custom_fields: [
        {
          id: 'cf_1',
          key: 'custom.brand',
          label: 'Brand',
          field_type: 'short_text',
          value: 'Acme',
          display_value: 'Acme',
        },
      ],
    }

    const brand: string | undefined = sdk.getCustomField(product, 'brand')?.display_value

    expect(brand).toBe('Acme')
  })
})
