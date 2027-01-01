import { DATA_FEED_ERROR_CODES, ID_PREFIXES } from '@spree/core'
import {
  boolean,
  index,
  integer,
  snakeCase,
  timestamp,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/pg-core'
import { prefixedId, timestamps, typeName } from '../../db/columns'

const DATA_FEED_TYPES = ['google', 'openai'] as const

export const dataFeeds = snakeCase.table(
  'spree_data_feeds',
  {
    id: prefixedId(ID_PREFIXES.data_feed).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store),
    name: varchar(),
    slug: varchar(),
    type: typeName(DATA_FEED_TYPES, {
      module: 'Spree::DataFeed',
      classes: { openai: 'Spree::DataFeed::OpenAi' },
    }),
    marketId: prefixedId(ID_PREFIXES.market),
    active: boolean().default(true),
    /** Set when a product changed and the files wait to be made again. */
    staleAt: timestamp(),
    ...timestamps,
  },
  (t) => [
    index().on(t.marketId),
    index().on(t.storeId),
    uniqueIndex().on(t.storeId, t.name),
    uniqueIndex().on(t.storeId, t.slug),
    index().on(t.storeId, t.slug, t.type),
    uniqueIndex().on(t.storeId, t.type),
  ],
)

export type DataFeed = typeof dataFeeds.$inferSelect
export type DataFeedId = DataFeed['id']

export const dataFeedFiles = snakeCase.table(
  'spree_data_feed_files',
  {
    id: prefixedId(ID_PREFIXES.data_feed_file).primaryKey(),
    dataFeedId: prefixedId(ID_PREFIXES.data_feed).notNull(),
    marketId: prefixedId(ID_PREFIXES.market).notNull(),
    locale: varchar().notNull(),
    itemCount: integer().notNull().default(0),
    errorCode: varchar({ enum: DATA_FEED_ERROR_CODES }),
    generatedAt: timestamp(),
    ...timestamps,
  },
  (t) => [uniqueIndex().on(t.dataFeedId, t.marketId, t.locale), index().on(t.marketId)],
)

export type DataFeedFile = typeof dataFeedFiles.$inferSelect
export type DataFeedFileId = DataFeedFile['id']
