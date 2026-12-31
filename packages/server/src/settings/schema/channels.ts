import { ID_PREFIXES } from '@spree/core'
import { sql } from 'drizzle-orm'
import { boolean, index, snakeCase, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { prefixedId, timestamps } from '../../db/columns'
import { preferences } from '../../db/preferences'
import { CHANNEL_PREFERENCES, type ChannelPreferences } from './preferences.generated'

export const channels = snakeCase.table(
  'spree_channels',
  {
    id: prefixedId(ID_PREFIXES.channel).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar().notNull(),
    code: varchar().notNull(),
    defaultCatalogId: prefixedId(ID_PREFIXES.catalog),
    active: boolean().notNull(),
    default: boolean().notNull(),
    preferences: preferences<ChannelPreferences>(CHANNEL_PREFERENCES),
    ...timestamps,
  },
  (t) => [
    index().on(t.defaultCatalogId),
    uniqueIndex().on(t.storeId).where(sql`${t.default} = true`),
    index().on(t.storeId),
    uniqueIndex().on(t.storeId, t.code),
  ],
)

export type Channel = typeof channels.$inferSelect
export type ChannelId = Channel['id']

export const channelStockLocations = snakeCase.table(
  'spree_channel_stock_locations',
  {
    channelId: prefixedId(ID_PREFIXES.channel).notNull(),
    stockLocationId: prefixedId(ID_PREFIXES.stock_location).notNull(),
    ...timestamps,
  },
  (t) => [
    index().on(t.channelId),
    uniqueIndex().on(t.channelId, t.stockLocationId),
    index().on(t.stockLocationId),
  ],
)

export type ChannelStockLocation = typeof channelStockLocations.$inferSelect
