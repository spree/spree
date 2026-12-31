import { ID_PREFIXES } from '@spree/core'
import { customType, index, snakeCase, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { integerEnum, prefixedId, timestamps, typeName } from '../../db/columns'
import { type PreferencesByType, preferences } from '../../db/preferences'
import { EXPORT_PREFERENCES, type ExportPreferencesMap } from './preferences.generated'

const EXPORT_TYPES = [
  'carts',
  'coupon_codes',
  'customers',
  'gift_cards',
  'invoices',
  'newsletter_subscribers',
  'orders',
  'price_list_prices',
  'product_translations',
  'products',
  'purchase_orders',
  'report',
] as const

/** Rails stores the filters as JSON text inside the JSON column. Text it cannot read is null. */
const searchParams = customType<{ data: Record<string, unknown> | null; driverData: unknown }>({
  dataType: () => 'jsonb',
  fromDriver: (stored) => {
    try {
      const params = typeof stored === 'string' ? JSON.parse(stored) : stored
      return params instanceof Object ? (params as Record<string, unknown>) : null
    } catch {
      return null
    }
  },
})

export const exports = snakeCase.table(
  'spree_exports',
  {
    id: prefixedId(ID_PREFIXES.export).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    number: varchar().notNull(),
    type: typeName(EXPORT_TYPES, { module: 'Spree::Exports' }).notNull(),
    userId: prefixedId(ID_PREFIXES.admin_user),
    sellerId: prefixedId(ID_PREFIXES.seller),
    /** The filters of the list that was exported. */
    searchParams: searchParams(),
    format: integerEnum({ csv: 0 }).notNull(),
    preferences: preferences<PreferencesByType<ExportPreferencesMap>>(EXPORT_PREFERENCES, 'type'),
    ...timestamps,
  },
  (t) => [
    index().on(t.format),
    uniqueIndex().on(t.number),
    index().on(t.sellerId),
    index().on(t.storeId),
    index().on(t.storeId, t.sellerId),
    index().on(t.userId),
  ],
)

export type Export = typeof exports.$inferSelect
export type ExportId = Export['id']
