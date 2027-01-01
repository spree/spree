import { ID_PREFIXES, RETURN_STATUSES, type ReturnStatus } from '@spree/core'
import {
  boolean,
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
  money,
  polymorphicId,
  prefixedId,
  timestamps,
  typeName,
} from '../../db/columns'

export const returns = snakeCase.table(
  'spree_returns',
  {
    id: prefixedId(ID_PREFIXES.return).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    number: varchar().notNull(),
    status: varchar({ enum: RETURN_STATUSES }).$type<ReturnStatus>().notNull().default('requested'),
    orderId: prefixedId(ID_PREFIXES.order).notNull(),
    stockLocationId: prefixedId(ID_PREFIXES.stock_location).notNull(),
    reasonId: prefixedId(ID_PREFIXES.return_reason),
    createdByType: typeName<Actor>(),
    createdById: polymorphicId(ACTOR_TYPES),
    memo: text(),
    approvedAt: timestamp(),
    receivedAt: timestamp(),
    refundedAt: timestamp(),
    canceledAt: timestamp(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.createdById),
    index().on(t.createdByType, t.createdById),
    uniqueIndex().on(t.number),
    index().on(t.orderId),
    index().on(t.reasonId),
    index().on(t.status),
    index().on(t.stockLocationId),
    index().on(t.storeId),
  ],
)

export type Return = typeof returns.$inferSelect
export type ReturnId = Return['id']

export const returnLineItems = snakeCase.table(
  'spree_return_line_items',
  {
    id: prefixedId(ID_PREFIXES.return_line_item).primaryKey(),
    returnId: prefixedId(ID_PREFIXES.return).notNull(),
    fulfillmentItemId: prefixedId(ID_PREFIXES.fulfillment_item).notNull(),
    lineItemId: prefixedId(ID_PREFIXES.line_item).notNull(),
    variantId: prefixedId(ID_PREFIXES.variant).notNull(),
    quantity: integer().notNull().default(1),
    receivedQuantity: integer().notNull().default(0),
    preTaxAmount: money().notNull().default('0'),
    resellable: boolean().notNull().default(true),
    includedTaxTotal: money().notNull().default('0'),
    additionalTaxTotal: money().notNull().default('0'),
    resellableQuantity: integer().notNull().default(0),
    ...timestamps,
  },
  (t) => [
    index().on(t.fulfillmentItemId),
    index().on(t.lineItemId),
    index().on(t.returnId),
    index().on(t.variantId),
  ],
)

export type ReturnLineItem = typeof returnLineItems.$inferSelect
export type ReturnLineItemId = ReturnLineItem['id']

export const returnReasons = snakeCase.table(
  'spree_return_reasons',
  {
    id: prefixedId(ID_PREFIXES.return_reason).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar(),
    active: boolean().default(true),
    ...timestamps,
  },
  (t) => [index().on(t.storeId), uniqueIndex().on(t.storeId, t.name)],
)

export type ReturnReason = typeof returnReasons.$inferSelect
export type ReturnReasonId = ReturnReason['id']
