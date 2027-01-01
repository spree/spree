import { getColumns } from 'drizzle-orm'
import { describe, expect, expectTypeOf, it } from 'vitest'
import { z } from 'zod'
import {
  calculatorPreferences,
  type calculators,
  channelPreferences,
  marketPreferences,
  paymentMethodRulePreferences,
  priceRulePreferences,
  promotionRulePreferences,
  storePreferences,
  stores,
} from '../src/db'

const stored = (value: unknown) => getColumns(stores).preferences.mapFromDriverValue(value)

describe('a preferences column', () => {
  it('has the stored settings under camelCase names, without secrets', () => {
    expect(
      stored({ guest_checkout: 'false', signing_private_key: 'sample', by_app: { some_key: 1 } }),
    ).toEqual({ guestCheckout: 'false', byApp: { some_key: 1 } })
  })
})

describe('the schemas of settings', () => {
  it('converts what is stored and fills in the rest', () => {
    const settings = storePreferences.parse(stored({ guest_checkout: 'false', weight_unit: 'kg' }))

    expect(settings).toMatchObject({ guestCheckout: false, weightUnit: 'kg', timezone: 'UTC' })
    expectTypeOf(settings.weightUnit).toEqualTypeOf<'g' | 'kg' | 'lb' | 'oz'>()
  })

  it('reads ids with their prefix', () => {
    const { channelIds } = priceRulePreferences.channel_rule.parse({
      channelIds: ['1', 'ch_A6das1igzR'],
    })

    expect(channelIds).toEqual(['ch_UkLWZg9DAJ', 'ch_A6das1igzR'])
    expectTypeOf(channelIds).toEqualTypeOf<`ch_${string}`[]>()
  })

  it('reads amounts by upper-case currency, without blank ones', () => {
    const minTotals = { eur: 5, USD: null, GBP: '' }
    expect(paymentMethodRulePreferences.order_total_rule.parse({ minTotals })).toEqual({
      minTotals: { EUR: '5' },
      maxTotals: {},
    })
  })

  it('keeps a stored null, and reads blank text as null', () => {
    expect(marketPreferences.parse({ returnWindowDays: null, withdrawalPeriodDays: '' })).toEqual({
      returnWindowDays: null,
      withdrawalPeriodDays: null,
    })
    expect(channelPreferences.parse({ guestCheckout: '' }).guestCheckout).toBeNull()
  })

  it('reads a blank choice as the default', () => {
    expect(storePreferences.parse({ weightUnit: '', unitSystem: ' ' })).toMatchObject({
      weightUnit: 'lb',
      unitSystem: 'imperial',
    })
  })

  it.each([
    ['1_000', 1000],
    [' 7 ', 7],
    ['', 0],
  ])('reads the text %j of an integer as Ruby does', (lowStockThreshold, expected) => {
    expect(storePreferences.parse({ lowStockThreshold }).lowStockThreshold).toBe(expected)
  })

  it('refuses a value the setting cannot have', () => {
    expect(storePreferences.safeParse({ weightUnit: 'stone' }).success).toBe(false)
    expect(storePreferences.safeParse({ lowStockThreshold: '30 days' }).success).toBe(false)
  })

  it('gives each record a default of its own', () => {
    priceRulePreferences.channel_rule.parse({}).channelIds.push('ch_UkLWZg9DAJ')
    expect(priceRulePreferences.channel_rule.parse({}).channelIds).toEqual([])
  })

  it('has the settings of each type', () => {
    const { amountMin, amountMax } = promotionRulePreferences.item_total.parse({ amountMin: 20 })
    expect(amountMin).toBe('20')
    expectTypeOf(amountMax).toEqualTypeOf<string | null>()

    const { delivery_method, promotion_action } = calculatorPreferences
    expect(delivery_method.flat_rate.parse({})).toHaveProperty('amounts')
    expect(promotion_action.flat_rate.parse({})).not.toHaveProperty('amounts')
    expectTypeOf<keyof typeof calculatorPreferences>().toExtend<
      typeof calculators.$inferSelect.calculableType
    >()
  })

  it('takes the settings an app adds', () => {
    const ownPreferences = storePreferences.extend({ loyaltyProgram: z.boolean().default(false) })
    expect(ownPreferences.parse(stored({ loyalty_program: true })).loyaltyProgram).toBe(true)
  })
})
