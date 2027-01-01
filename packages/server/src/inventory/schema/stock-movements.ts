import { ID_PREFIXES, STOCK_MOVEMENT_KINDS } from '@spree/core'
import { index, integer, snakeCase, varchar } from 'drizzle-orm/pg-core'
import { money, prefixedId, timestamps } from '../../db/columns'

/** One change of a stock level, with what caused it. */
export const stockMovements = snakeCase.table(
  'spree_stock_movements',
  {
    id: prefixedId(ID_PREFIXES.stock_movement).primaryKey(),
    kind: varchar({ enum: STOCK_MOVEMENT_KINDS }),
    stockLevelId: prefixedId(ID_PREFIXES.stock_level),
    orderId: prefixedId(ID_PREFIXES.order),
    fulfillmentId: prefixedId(ID_PREFIXES.fulfillment),
    returnId: prefixedId(ID_PREFIXES.return),
    exchangeId: prefixedId(ID_PREFIXES.exchange),
    stockTransferId: prefixedId(ID_PREFIXES.stock_transfer),
    purchaseOrderId: prefixedId(ID_PREFIXES.purchase_order),
    stockReceiptId: prefixedId(ID_PREFIXES.stock_receipt),
    quantity: integer().default(0),
    reason: varchar(),
    unitCost: money(),
    ...timestamps,
  },
  (t) => [
    index().on(t.exchangeId),
    index().on(t.fulfillmentId),
    index().on(t.kind),
    index().on(t.orderId),
    index().on(t.purchaseOrderId),
    index().on(t.returnId),
    index().on(t.stockLevelId),
    index().on(t.stockLevelId, t.createdAt),
    index().on(t.stockReceiptId),
    index().on(t.stockTransferId),
  ],
)

export type StockMovement = typeof stockMovements.$inferSelect
export type StockMovementId = StockMovement['id']
