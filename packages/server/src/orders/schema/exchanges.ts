import { EXCHANGE_STATUSES, type ExchangeStatus, ID_PREFIXES } from '@spree/core'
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

export const exchanges = snakeCase.table(
  'spree_exchanges',
  {
    id: prefixedId(ID_PREFIXES.exchange).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    number: varchar().notNull(),
    status: varchar({ enum: EXCHANGE_STATUSES })
      .$type<ExchangeStatus>()
      .notNull()
      .default('requested'),
    orderId: prefixedId(ID_PREFIXES.order).notNull(),
    stockLocationId: prefixedId(ID_PREFIXES.stock_location).notNull(),
    reasonId: prefixedId(ID_PREFIXES.return_reason),
    createdByType: typeName<Actor>(),
    createdById: polymorphicId(ACTOR_TYPES),
    memo: text(),
    approvedAt: timestamp(),
    receivedAt: timestamp(),
    fulfilledAt: timestamp(),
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

export type Exchange = typeof exchanges.$inferSelect
export type ExchangeId = Exchange['id']

export const exchangeLineItems = snakeCase.table(
  'spree_exchange_line_items',
  {
    id: prefixedId(ID_PREFIXES.exchange_line_item).primaryKey(),
    exchangeId: prefixedId(ID_PREFIXES.exchange).notNull(),
    fulfillmentItemId: prefixedId(ID_PREFIXES.fulfillment_item).notNull(),
    lineItemId: prefixedId(ID_PREFIXES.line_item).notNull(),
    originalVariantId: prefixedId(ID_PREFIXES.variant).notNull(),
    newVariantId: prefixedId(ID_PREFIXES.variant).notNull(),
    quantity: integer().notNull().default(1),
    receivedQuantity: integer().notNull().default(0),
    resellable: boolean().notNull().default(true),
    originalIncludedTaxTotal: money().notNull().default('0'),
    originalAdditionalTaxTotal: money().notNull().default('0'),
    newIncludedTaxTotal: money().notNull().default('0'),
    newAdditionalTaxTotal: money().notNull().default('0'),
    resellableQuantity: integer().notNull().default(0),
    ...timestamps,
  },
  (t) => [
    index().on(t.exchangeId),
    index().on(t.fulfillmentItemId),
    index().on(t.lineItemId),
    index().on(t.newVariantId),
    index().on(t.originalVariantId),
  ],
)

export type ExchangeLineItem = typeof exchangeLineItems.$inferSelect
export type ExchangeLineItemId = ExchangeLineItem['id']
