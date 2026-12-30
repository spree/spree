import { describe, expect, it } from 'vitest'
import { countryCodeSchema, currencyCodeSchema, localeCodeSchema } from './iso-codes'

describe('code list schemas', () => {
  it('accept only codes on the list, not every code of the right shape', () => {
    expect(countryCodeSchema.safeParse('PL').success).toBe(true)
    expect(countryCodeSchema.safeParse('XX').success).toBe(false)

    expect(currencyCodeSchema.safeParse('EUR').success).toBe(true)
    expect(currencyCodeSchema.safeParse('ABC').success).toBe(false)

    expect(localeCodeSchema.safeParse('pt-BR').success).toBe(true)
    expect(localeCodeSchema.safeParse('xx-YY').success).toBe(false)
  })
})
