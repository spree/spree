import { ID_PREFIXES } from '@spree/core'
import { boolean, index, numeric, snakeCase, varchar } from 'drizzle-orm/pg-core'
import { metadata, prefixedId, softDelete, timestamps } from '../../db/columns'

export const taxRates = snakeCase.table(
  'spree_tax_rates',
  {
    id: prefixedId(ID_PREFIXES.tax_rate).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store),
    name: varchar(),
    taxCategoryId: prefixedId(ID_PREFIXES.tax_category),
    amount: numeric({ precision: 8, scale: 5 }),
    includedInPrice: boolean(),
    showRateInLabel: boolean().default(true),
    countryCode: varchar(),
    stateCode: varchar(),
    metadata: metadata(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.countryCode, t.stateCode),
    index().on(t.deletedAt),
    index().on(t.includedInPrice),
    index().on(t.showRateInLabel),
    index().on(t.storeId),
    index().on(t.taxCategoryId),
  ],
)

export type TaxRate = typeof taxRates.$inferSelect
export type TaxRateId = TaxRate['id']
