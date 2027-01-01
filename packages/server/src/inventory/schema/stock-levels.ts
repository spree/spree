import { ID_PREFIXES } from '@spree/core'
import { sql } from 'drizzle-orm'
import { boolean, index, integer, snakeCase, timestamp, uniqueIndex } from 'drizzle-orm/pg-core'
import { metadata, prefixedId, softDelete, timestamps } from '../../db/columns'

/** The stock of a variant at a location. What is left to sell is
 * `countOnHand - allocatedCount`, less `reservedCount` when the store holds stock for
 * checkouts. */
export const stockLevels = snakeCase.table(
  'spree_stock_levels',
  {
    id: prefixedId(ID_PREFIXES.stock_level).primaryKey(),
    stockLocationId: prefixedId(ID_PREFIXES.stock_location),
    variantId: prefixedId(ID_PREFIXES.variant),
    countOnHand: integer().notNull().default(0),
    backorderable: boolean().default(false),
    /** Units that placed orders are waiting for. */
    allocatedCount: integer().notNull().default(0),
    /** Units held for open checkouts. */
    reservedCount: integer().notNull().default(0),
    /** Units on their way from a supplier or another location. */
    incomingCount: integer().notNull().default(0),
    metadata: metadata(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.backorderable),
    index().on(t.deletedAt),
    index().on(t.stockLocationId),
    index().on(t.stockLocationId, t.variantId),
    uniqueIndex().on(t.stockLocationId, t.variantId, t.deletedAt),
    index().on(t.variantId),
    uniqueIndex().on(t.variantId, t.stockLocationId).where(sql`${t.deletedAt} is null`),
  ],
)

export type StockLevel = typeof stockLevels.$inferSelect
export type StockLevelId = StockLevel['id']

/** Units held for a checkout until `expiresAt`. */
export const stockReservations = snakeCase.table(
  'spree_stock_reservations',
  {
    id: prefixedId(ID_PREFIXES.stock_reservation).primaryKey(),
    stockLevelId: prefixedId(ID_PREFIXES.stock_level).notNull(),
    lineItemId: prefixedId(ID_PREFIXES.line_item).notNull(),
    orderId: prefixedId(ID_PREFIXES.order),
    cartId: prefixedId(ID_PREFIXES.cart),
    quantity: integer().notNull(),
    expiresAt: timestamp().notNull(),
    ...timestamps,
  },
  (t) => [
    index().on(t.cartId),
    index().on(t.expiresAt),
    index().on(t.lineItemId),
    index().on(t.orderId),
    index().on(t.stockLevelId, t.expiresAt),
    uniqueIndex().on(t.stockLevelId, t.lineItemId),
  ],
)

export type StockReservation = typeof stockReservations.$inferSelect
export type StockReservationId = StockReservation['id']
