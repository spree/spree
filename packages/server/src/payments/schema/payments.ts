import {
  ID_PREFIXES,
  PAYMENT_CAPTURE_EVENT_STATUSES,
  PAYMENT_FAILURE_KINDS,
  PAYMENT_STATUSES,
  type PaymentCaptureEventStatus,
  type PaymentStatus,
} from '@spree/core'
import { sql } from 'drizzle-orm'
import { index, snakeCase, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { metadata, money, polymorphicId, prefixedId, timestamps, typeName } from '../../db/columns'

export const payments = snakeCase.table(
  'spree_payments',
  {
    id: prefixedId(ID_PREFIXES.payment).primaryKey(),
    number: varchar(),
    status: varchar({ enum: PAYMENT_STATUSES }).$type<PaymentStatus>().default('checkout'),
    orderId: prefixedId(ID_PREFIXES.order),
    paymentMethodId: prefixedId(ID_PREFIXES.payment_method),
    cartId: prefixedId(ID_PREFIXES.cart),
    /** Set instead of `orderId` when the payment covers several orders. */
    orderGroupId: prefixedId(ID_PREFIXES.order_group),
    amount: money().notNull().default('0'),
    sourceType: typeName<'credit_card' | 'payment_source' | 'store_credit'>(),
    sourceId: polymorphicId(['credit_card', 'payment_source', 'store_credit']),
    /** The provider's id of the payment. */
    responseCode: varchar(),
    avsResponse: varchar(),
    cvvResponseCode: varchar(),
    cvvResponseMessage: varchar(),
    initiator: varchar({ enum: ['merchant'] }),
    failureKind: varchar({ enum: PAYMENT_FAILURE_KINDS }),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.cartId),
    index().on(t.createdAt),
    uniqueIndex().on(t.number),
    index().on(t.orderGroupId),
    index().on(t.orderId),
    uniqueIndex()
      .on(t.orderId, t.paymentMethodId, t.responseCode)
      .where(sql`${t.responseCode} is not null`),
    index().on(t.paymentMethodId),
    index().on(t.sourceId, t.sourceType),
  ],
)

export type Payment = typeof payments.$inferSelect
export type PaymentId = Payment['id']

export const paymentCaptureEvents = snakeCase.table(
  'spree_payment_capture_events',
  {
    id: prefixedId(ID_PREFIXES.payment_capture_event).primaryKey(),
    status: varchar({ enum: PAYMENT_CAPTURE_EVENT_STATUSES }).$type<PaymentCaptureEventStatus>(),
    paymentId: prefixedId(ID_PREFIXES.payment),
    amount: money().default('0'),
    transactionId: varchar(),
    ...timestamps,
  },
  (t) => [index().on(t.paymentId), index().on(t.transactionId)],
)

export type PaymentCaptureEvent = typeof paymentCaptureEvents.$inferSelect
export type PaymentCaptureEventId = PaymentCaptureEvent['id']

/** The part of a shared payment that belongs to one order. */
export const paymentSplits = snakeCase.table(
  'spree_payment_splits',
  {
    id: prefixedId(ID_PREFIXES.payment_split).primaryKey(),
    paymentId: prefixedId(ID_PREFIXES.payment).notNull(),
    orderId: prefixedId(ID_PREFIXES.order).notNull(),
    authorizedAmount: money().notNull().default('0'),
    capturedAmount: money().notNull().default('0'),
    refundedAmount: money().notNull().default('0'),
    currency: varchar().notNull(),
    claimedAmount: money().notNull().default('0'),
    ...timestamps,
  },
  (t) => [index().on(t.orderId), uniqueIndex().on(t.paymentId, t.orderId)],
)

export type PaymentSplit = typeof paymentSplits.$inferSelect
export type PaymentSplitId = PaymentSplit['id']
