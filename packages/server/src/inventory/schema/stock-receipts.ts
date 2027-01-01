import { ID_PREFIXES, STOCK_RECEIPT_REJECTION_REASONS } from '@spree/core'
import {
  index,
  integer,
  snakeCase,
  text,
  timestamp,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/pg-core'
import {
  ACTOR_TYPES,
  type Actor,
  metadata,
  polymorphicId,
  prefixedId,
  timestamps,
  typeName,
} from '../../db/columns'

export const stockReceipts = snakeCase.table(
  'spree_stock_receipts',
  {
    id: prefixedId(ID_PREFIXES.stock_receipt).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    number: varchar().notNull(),
    receivableType: typeName<'purchase_order' | 'stock_transfer'>().notNull(),
    receivableId: polymorphicId(['purchase_order', 'stock_transfer']).notNull(),
    reference: varchar(),
    receivedByType: typeName<Actor>(),
    receivedById: polymorphicId(ACTOR_TYPES),
    notes: text(),
    receivedAt: timestamp().notNull(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    uniqueIndex().on(t.number),
    index().on(t.receivableType, t.receivableId),
    index().on(t.receivedById),
    index().on(t.receivedByType, t.receivedById),
    index().on(t.storeId),
  ],
)

export type StockReceipt = typeof stockReceipts.$inferSelect
export type StockReceiptId = StockReceipt['id']

export const stockReceiptItems = snakeCase.table(
  'spree_stock_receipt_items',
  {
    id: prefixedId(ID_PREFIXES.stock_receipt_item).primaryKey(),
    stockReceiptId: prefixedId(ID_PREFIXES.stock_receipt).notNull(),
    lineType: typeName<'purchase_order_item' | 'stock_transfer_item'>().notNull(),
    lineId: polymorphicId(['purchase_order_item', 'stock_transfer_item']).notNull(),
    quantityAccepted: integer().notNull().default(0),
    quantityRejected: integer().notNull().default(0),
    rejectionReason: varchar({ enum: STOCK_RECEIPT_REJECTION_REASONS }),
    notes: text(),
    ...timestamps,
  },
  (t) => [index().on(t.lineType, t.lineId), index().on(t.stockReceiptId)],
)

export type StockReceiptItem = typeof stockReceiptItems.$inferSelect
export type StockReceiptItemId = StockReceiptItem['id']
