import { ID_PREFIXES, REFUND_STATUSES, type RefundStatus } from '@spree/core'
import { boolean, index, snakeCase, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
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

export const refunds = snakeCase.table(
  'spree_refunds',
  {
    id: prefixedId(ID_PREFIXES.refund).primaryKey(),
    status: varchar({ enum: REFUND_STATUSES }).$type<RefundStatus>(),
    paymentId: prefixedId(ID_PREFIXES.payment),
    refundReasonId: prefixedId(ID_PREFIXES.refund_reason),
    orderId: prefixedId(ID_PREFIXES.order),
    amount: money().notNull().default('0'),
    transactionId: varchar(),
    refunderType: typeName<Actor>(),
    refunderId: polymorphicId(ACTOR_TYPES),
    originatorType: typeName<'claim' | 'exchange' | 'return'>(),
    originatorId: polymorphicId(['claim', 'exchange', 'return']),
    taxAmount: money().notNull().default('0'),
    failureReason: varchar(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.orderId),
    index().on(t.originatorType, t.originatorId),
    index().on(t.paymentId),
    index().on(t.refundReasonId),
    index().on(t.refunderId),
    index().on(t.refunderType, t.refunderId),
    index().on(t.transactionId),
  ],
)

export type Refund = typeof refunds.$inferSelect
export type RefundId = Refund['id']

export const refundReasons = snakeCase.table(
  'spree_refund_reasons',
  {
    id: prefixedId(ID_PREFIXES.refund_reason).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar(),
    active: boolean().default(true),
    ...timestamps,
  },
  (t) => [index().on(t.storeId), uniqueIndex().on(t.storeId, t.name)],
)

export type RefundReason = typeof refundReasons.$inferSelect
export type RefundReasonId = RefundReason['id']
