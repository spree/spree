import { type Column, getColumns } from 'drizzle-orm'
import { drizzle } from 'drizzle-orm/node-postgres'
import { snakeCase } from 'drizzle-orm/pg-core'
import { describe, expect, expectTypeOf, it } from 'vitest'
import {
  calculators,
  channels,
  hasType,
  paymentMethodRules,
  preferences,
  promotionRules,
  stores,
} from '../src/db'
import { type PreferencesOf, readPreferences } from '../src/db/preferences'

type Mappers = Record<'rows', (selected: unknown[]) => (rows: unknown[][]) => unknown[]>

/** Reads one row as a query for these columns does. */
function read(columns: Record<string, Column>, values: unknown[]) {
  const db = drizzle.mock()
  readPreferences(db)
  const { mapperGenerators } = (db as unknown as { dialect: { mapperGenerators: Mappers } }).dialect
  const selected = Object.entries(columns).map(([key, field]) => ({
    path: [key],
    field,
    fieldType: 'Column',
    codec: undefined,
    arrayDimensions: undefined,
  }))
  return mapperGenerators.rows(selected)([values])[0] as Record<string, Record<string, unknown>>
}

const EXAMPLE = {
  channelIds: { type: 'id', prefix: 'ch', list: true, default: [] },
  limit: { type: 'integer', nullable: true, default: 5 },
  token: { type: 'secret' },
  policy: { type: 'string', values: ['any', 'all'], default: 'any' },
} as const
const examples = snakeCase.table('examples', {
  preferences: preferences<PreferencesOf<typeof EXAMPLE>>(EXAMPLE),
})

describe('preferences', () => {
  const { type, preferences: ofRule } = getColumns(promotionRules)

  it('fills in what is not stored, and never returns a secret', () => {
    const row = read({ preferences: examples.preferences }, [
      { channel_ids: [1, 'ch_A6das1igzR'], token: 'sample', added_by_app: { some_key: 1 } },
    ])

    expect(row.preferences).toEqual({
      channelIds: ['ch_UkLWZg9DAJ', 'ch_A6das1igzR'],
      limit: 5,
      policy: 'any',
      addedByApp: { some_key: 1 },
    })
  })

  it('keeps a stored null', () => {
    const row = read({ preferences: examples.preferences }, [{ limit: null }])
    expect(row.preferences?.limit).toBeNull()
  })

  it('reads a blank class name as null', () => {
    const { preferences: ofChannel } = getColumns(channels)
    const row = read({ preferences: ofChannel }, [{ order_routing_strategy: '' }])
    expect(row.preferences?.orderRoutingStrategy).toBeNull()
  })

  it('reads amounts by upper-case currency, without blank ones', () => {
    const { type: ofPayment, preferences: settings } = getColumns(paymentMethodRules)
    const row = read({ type: ofPayment, preferences: settings }, [
      'Spree::PaymentMethodRules::OrderTotalRule',
      { min_totals: { eur: 5, USD: null, GBP: '' } },
    ])
    expect(row.preferences).toEqual({ minTotals: { EUR: '5' }, maxTotals: {} })
  })

  it.each([
    ['1_000', 1000],
    [' 7 ', 7],
    ['', null],
    ['1e3', '1e3'],
    ['30 days', '30 days'],
  ])('reads the text %j of an integer as Ruby does', (stored, expected) => {
    const row = read({ preferences: examples.preferences }, [{ limit: stored }])
    expect(row.preferences?.limit).toBe(expected)
  })

  it('gives each record a default of its own', () => {
    const first = read({ preferences: examples.preferences }, [null])
    const channelIds = first.preferences?.channelIds as string[]
    channelIds.push('ch_UkLWZg9DAJ')

    const second = read({ preferences: examples.preferences }, [null])
    expect(second.preferences?.channelIds).toEqual([])
  })

  it('is null for the missing record of a left join', () => {
    const { id, preferences: ofStore } = getColumns(stores)
    expect(read({ id, preferences: ofStore }, [null, null]).preferences).toBeNull()
  })

  it('has no defaults without the type', () => {
    const row = read({ preferences: ofRule }, [{ amount_min: 20, channel_ids: ['1'] }])
    expect(row.preferences).toEqual({ amountMin: '20', channelIds: ['ch_UkLWZg9DAJ'] })
  })

  it("leaves the values of an app's own type as they are", () => {
    const row = read({ type, preferences: ofRule }, ['Acme::Tier', { amount_min: 20 }])
    expect(row.preferences).toEqual({ amountMin: 20 })
  })

  it('tells the calculators of a delivery method and a promotion apart', () => {
    const { calculableType, type: ofCalculator, preferences: settings } = getColumns(calculators)
    const columns = { calculableType, type: ofCalculator, preferences: settings }

    const delivery = read(columns, [
      'Spree::DeliveryMethod',
      'Spree::Calculator::Shipping::FlatRate',
      {},
    ])
    const promotion = read(columns, ['Spree::PromotionAction', 'Spree::Calculator::FlatRate', {}])
    expect(delivery.preferences).toEqual({ amounts: {}, amount: '0', currency: null })
    expect(promotion.preferences).toEqual({
      amount: '0',
      currency: null,
      applyOnlyOnFullPricedItems: false,
    })
  })
})

it('knows the settings of a record by its type', () => {
  const rule = {
    type: 'item_total',
    preferences: { amountMin: '100' },
  } as typeof promotionRules.$inferSelect

  expect(hasType(rule, 'market')).toBe(false)
  if (!hasType(rule, 'item_total')) throw new Error('is an item_total rule')
  expectTypeOf(rule.preferences.amountMin).toEqualTypeOf<string>()
  expectTypeOf(rule.preferences.amountMax).toEqualTypeOf<string | null>()
  // @ts-expect-error A setting of another type.
  expect(rule.preferences.marketIds).toBeUndefined()

  type Store = typeof stores.$inferSelect
  expectTypeOf<Store['preferences']['guestCheckout']>().toEqualTypeOf<boolean>()
  expectTypeOf<Store['preferences']>().not.toHaveProperty('signingPrivateKey')
})
