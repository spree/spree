import { ID_PREFIXES, PURCHASE_ORDER_STATUSES, type PurchaseOrderStatus } from '@spree/core'
import {
  date,
  index,
  integer,
  snakeCase,
  text,
  timestamp,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/pg-core'
import { metadata, money, prefixedId, timestamps } from '../../db/columns'

export const purchaseOrders = snakeCase.table(
  'spree_purchase_orders',
  {
    id: prefixedId(ID_PREFIXES.purchase_order).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    number: varchar().notNull(),
    status: varchar({ enum: PURCHASE_ORDER_STATUSES })
      .$type<PurchaseOrderStatus>()
      .default('draft'),
    supplierId: prefixedId(ID_PREFIXES.supplier).notNull(),
    destinationLocationId: prefixedId(ID_PREFIXES.stock_location).notNull(),
    createdById: prefixedId(ID_PREFIXES.admin_user),
    currency: varchar().notNull(),
    reference: varchar(),
    expectedAt: date(),
    notes: text(),
    cancelBy: date(),
    closeReason: text(),
    orderedAt: timestamp(),
    receivedAt: timestamp(),
    closedShortAt: timestamp(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.destinationLocationId),
    uniqueIndex().on(t.number),
    index().on(t.status),
    index().on(t.storeId),
    index().on(t.supplierId),
  ],
)

export type PurchaseOrder = typeof purchaseOrders.$inferSelect
export type PurchaseOrderId = PurchaseOrder['id']

export const purchaseOrderItems = snakeCase.table(
  'spree_purchase_order_items',
  {
    id: prefixedId(ID_PREFIXES.purchase_order_item).primaryKey(),
    purchaseOrderId: prefixedId(ID_PREFIXES.purchase_order).notNull(),
    variantId: prefixedId(ID_PREFIXES.variant).notNull(),
    quantityOrdered: integer().notNull().default(0),
    quantityReceived: integer().notNull().default(0),
    unitCost: money().notNull().default('0'),
    quantityRejected: integer().notNull().default(0),
    ...timestamps,
  },
  (t) => [
    index().on(t.purchaseOrderId),
    uniqueIndex().on(t.purchaseOrderId, t.variantId),
    index().on(t.variantId),
  ],
)

export type PurchaseOrderItem = typeof purchaseOrderItems.$inferSelect
export type PurchaseOrderItemId = PurchaseOrderItem['id']
