import {
  type FeeKind,
  ID_PREFIXES,
  ORDER_CHANGE_ACTION_KINDS,
  ORDER_CHANGE_STATUSES,
  type OrderChangeActionKind,
  type OrderChangeStatus,
} from '@spree/core'
import { sql } from 'drizzle-orm'
import {
  index,
  integer,
  numeric,
  snakeCase,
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

/** An edit, a return or an exchange applied to a placed order. */
export const orderChanges = snakeCase.table(
  'spree_order_changes',
  {
    id: prefixedId(ID_PREFIXES.order_change).primaryKey(),
    status: varchar({ enum: ORDER_CHANGE_STATUSES })
      .$type<OrderChangeStatus>()
      .notNull()
      .default('pending'),
    orderId: prefixedId(ID_PREFIXES.order).notNull(),
    returnId: prefixedId(ID_PREFIXES.return),
    exchangeId: prefixedId(ID_PREFIXES.exchange),
    claimId: prefixedId(ID_PREFIXES.claim),
    requestedByType: typeName<Actor>(),
    requestedById: polymorphicId(ACTOR_TYPES),
    confirmedByType: typeName<Actor>(),
    confirmedById: polymorphicId(ACTOR_TYPES),
    canceledByType: typeName<Actor>(),
    canceledById: polymorphicId(ACTOR_TYPES),
    previousTotal: numeric({ precision: 10, scale: 2 }),
    newTotal: numeric({ precision: 10, scale: 2 }),
    requestedAt: timestamp(),
    confirmedAt: timestamp(),
    canceledAt: timestamp(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.canceledByType, t.canceledById),
    index().on(t.claimId),
    index().on(t.confirmedByType, t.confirmedById),
    index().on(t.exchangeId),
    uniqueIndex().on(t.orderId).where(sql`${t.status} in ('pending', 'requested')`),
    index().on(t.orderId),
    index().on(t.requestedByType, t.requestedById),
    index().on(t.returnId),
    index().on(t.status),
  ],
)

export type OrderChange = typeof orderChanges.$inferSelect
export type OrderChangeId = OrderChange['id']

export const orderChangeActions = snakeCase.table(
  'spree_order_change_actions',
  {
    id: prefixedId(ID_PREFIXES.order_change_action).primaryKey(),
    label: varchar(),
    kind: varchar({ enum: ORDER_CHANGE_ACTION_KINDS }).$type<OrderChangeActionKind>().notNull(),
    orderChangeId: prefixedId(ID_PREFIXES.order_change).notNull(),
    lineItemId: prefixedId(ID_PREFIXES.line_item),
    variantId: prefixedId(ID_PREFIXES.variant),
    fulfillmentId: prefixedId(ID_PREFIXES.fulfillment),
    deliveryMethodId: prefixedId(ID_PREFIXES.delivery_method),
    discountId: prefixedId(ID_PREFIXES.discount),
    feeId: prefixedId(ID_PREFIXES.fee),
    feeKind: varchar().$type<FeeKind>(),
    quantity: integer(),
    /** Of a discount: an amount, or a percentage when `valueType` is `percent`. */
    value: money(),
    valueType: varchar({ enum: ['flat', 'percent'] }),
    amount: money(),
    position: integer().notNull().default(0),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.deliveryMethodId),
    index().on(t.discountId),
    index().on(t.feeId),
    index().on(t.fulfillmentId),
    index().on(t.lineItemId),
    index().on(t.orderChangeId),
    index().on(t.variantId),
  ],
)

export type OrderChangeAction = typeof orderChangeActions.$inferSelect
export type OrderChangeActionId = OrderChangeAction['id']
