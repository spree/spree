import { ID_PREFIXES } from '@spree/core'
import { sql } from 'drizzle-orm'
import { index, integer, snakeCase, timestamp, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { money, prefixedId, softDelete, timestamps } from '../../db/columns'

export const prices = snakeCase.table(
  'spree_prices',
  {
    id: prefixedId(ID_PREFIXES.price).primaryKey(),
    variantId: prefixedId(ID_PREFIXES.variant).notNull(),
    /** Null for a base price. */
    priceListId: prefixedId(ID_PREFIXES.price_list),
    amount: money(),
    currency: varchar(),
    compareAtAmount: money(),
    /** The quantity the price starts at. */
    minQuantity: integer().notNull().default(1),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.deletedAt),
    index().on(t.priceListId),
    index().on(t.variantId),
    uniqueIndex()
      .on(t.variantId, t.currency)
      .where(sql`${t.priceListId} is null and ${t.deletedAt} is null and ${t.amount} is not null`),
    uniqueIndex()
      .on(t.variantId, t.currency, t.priceListId, t.minQuantity)
      .where(
        sql`${t.priceListId} is not null and ${t.deletedAt} is null and ${t.amount} is not null`,
      ),
  ],
)

export type Price = typeof prices.$inferSelect
export type PriceId = Price['id']

/** What a price was before it changed. */
export const priceHistories = snakeCase.table(
  'spree_price_histories',
  {
    id: prefixedId(ID_PREFIXES.price_history).primaryKey(),
    priceId: prefixedId(ID_PREFIXES.price).notNull(),
    variantId: prefixedId(ID_PREFIXES.variant).notNull(),
    amount: money().notNull(),
    compareAtAmount: money(),
    currency: varchar().notNull(),
    recordedAt: timestamp().notNull(),
    createdAt: timestamp().notNull(),
  },
  (t) => [
    index().on(t.priceId, t.recordedAt),
    index().on(t.recordedAt),
    index().on(t.variantId, t.currency, t.recordedAt),
  ],
)

export type PriceHistory = typeof priceHistories.$inferSelect
export type PriceHistoryId = PriceHistory['id']
