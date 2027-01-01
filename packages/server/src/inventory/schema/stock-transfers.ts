import { ID_PREFIXES, STOCK_TRANSFER_STATUSES, type StockTransferStatus } from '@spree/core'
import {
  index,
  integer,
  snakeCase,
  text,
  timestamp,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/pg-core'
import { metadata, prefixedId, softDelete, timestamps } from '../../db/columns'

export const stockTransfers = snakeCase.table(
  'spree_stock_transfers',
  {
    id: prefixedId(ID_PREFIXES.stock_transfer).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store),
    number: varchar(),
    status: varchar({ enum: STOCK_TRANSFER_STATUSES })
      .$type<StockTransferStatus>()
      .default('draft'),
    sourceLocationId: prefixedId(ID_PREFIXES.stock_location),
    destinationLocationId: prefixedId(ID_PREFIXES.stock_location),
    createdById: prefixedId(ID_PREFIXES.admin_user),
    reference: varchar(),
    notes: text(),
    closeReason: text(),
    shippedAt: timestamp(),
    receivedAt: timestamp(),
    closedShortAt: timestamp(),
    metadata: metadata(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.deletedAt),
    index().on(t.destinationLocationId),
    uniqueIndex().on(t.number),
    index().on(t.sourceLocationId),
    index().on(t.status),
    index().on(t.storeId),
  ],
)

export type StockTransfer = typeof stockTransfers.$inferSelect
export type StockTransferId = StockTransfer['id']

export const stockTransferItems = snakeCase.table(
  'spree_stock_transfer_items',
  {
    id: prefixedId(ID_PREFIXES.stock_transfer_item).primaryKey(),
    stockTransferId: prefixedId(ID_PREFIXES.stock_transfer).notNull(),
    variantId: prefixedId(ID_PREFIXES.variant).notNull(),
    quantityShipped: integer().notNull().default(0),
    quantityReceived: integer().notNull().default(0),
    quantityRejected: integer().notNull().default(0),
    ...timestamps,
  },
  (t) => [
    index().on(t.stockTransferId),
    uniqueIndex().on(t.stockTransferId, t.variantId),
    index().on(t.variantId),
  ],
)

export type StockTransferItem = typeof stockTransferItems.$inferSelect
export type StockTransferItemId = StockTransferItem['id']
