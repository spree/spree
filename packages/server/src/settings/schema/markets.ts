import { ID_PREFIXES } from '@spree/core'
import { sql } from 'drizzle-orm'
import { boolean, index, integer, snakeCase, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { prefixedId, softDelete, timestamps, typeName } from '../../db/columns'
import { preferences } from '../../db/preferences'
import { MARKET_PREFERENCES, type MarketPreferences } from './preferences.generated'

const TAX_PROVIDERS = ['internal'] as const

export const markets = snakeCase.table(
  'spree_markets',
  {
    id: prefixedId(ID_PREFIXES.market).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar().notNull(),
    businessEntityId: prefixedId(ID_PREFIXES.business_entity),
    currency: varchar().notNull(),
    defaultLocale: varchar().notNull(),
    /** Codes separated by commas. */
    supportedLocales: varchar(),
    taxInclusive: boolean().notNull(),
    default: boolean().notNull(),
    position: integer().notNull(),
    taxProvider: typeName(TAX_PROVIDERS, { module: 'Spree::TaxProvider', family: 'TaxProvider' }),
    preferences: preferences<MarketPreferences>(MARKET_PREFERENCES),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.businessEntityId),
    index().on(t.deletedAt),
    index().on(t.storeId),
    index().on(t.storeId, t.default).where(sql`${t.deletedAt} is null`),
    uniqueIndex().on(t.storeId, t.name).where(sql`${t.deletedAt} is null`),
    index().on(t.storeId, t.position),
  ],
)

export type Market = typeof markets.$inferSelect
export type MarketId = Market['id']

/** A country a market sells to. */
export const marketCountries = snakeCase.table(
  'spree_market_countries',
  {
    marketId: prefixedId(ID_PREFIXES.market).notNull(),
    countryCode: varchar(),
    ...timestamps,
  },
  (t) => [index().on(t.marketId), uniqueIndex().on(t.marketId, t.countryCode)],
)

export type MarketCountry = typeof marketCountries.$inferSelect
