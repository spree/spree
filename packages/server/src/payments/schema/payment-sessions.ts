import {
  ID_PREFIXES,
  PAYMENT_SESSION_STATUSES,
  PAYMENT_SETUP_SESSION_STATUSES,
  type PaymentSessionStatus,
  type PaymentSetupSessionStatus,
} from '@spree/core'
import { index, jsonb, snakeCase, timestamp, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import {
  money,
  polymorphicId,
  prefixedId,
  softDelete,
  timestamps,
  typeName,
} from '../../db/columns'

const PAYMENT_SESSION_TYPES = ['bogus'] as const

export const paymentSessions = snakeCase.table(
  'spree_payment_sessions',
  {
    id: prefixedId(ID_PREFIXES.payment_session).primaryKey(),
    type: typeName(PAYMENT_SESSION_TYPES, { module: 'Spree::PaymentSessions' }).notNull(),
    status: varchar({ enum: PAYMENT_SESSION_STATUSES })
      .$type<PaymentSessionStatus>()
      .notNull()
      .default('pending'),
    orderId: prefixedId(ID_PREFIXES.order),
    paymentMethodId: prefixedId(ID_PREFIXES.payment_method).notNull(),
    customerId: prefixedId(ID_PREFIXES.customer),
    cartId: prefixedId(ID_PREFIXES.cart),
    amount: money().notNull(),
    currency: varchar().notNull(),
    externalId: varchar().notNull(),
    /** The tax number the amount was taxed with, as Ruby wrote it: its company id is the raw number. */
    taxIdentifierSnapshot: jsonb().$type<Record<string, unknown>>(),
    expiresAt: timestamp(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.cartId),
    index().on(t.customerId),
    index().on(t.deletedAt),
    index().on(t.expiresAt),
    index().on(t.externalId),
    index().on(t.orderId),
    uniqueIndex().on(t.orderId, t.paymentMethodId, t.externalId),
    index().on(t.paymentMethodId),
    index().on(t.status),
    index().on(t.type),
  ],
)

export type PaymentSession = typeof paymentSessions.$inferSelect
export type PaymentSessionId = PaymentSession['id']

const PAYMENT_SETUP_SESSION_TYPES = ['bogus'] as const

export const paymentSetupSessions = snakeCase.table(
  'spree_payment_setup_sessions',
  {
    id: prefixedId(ID_PREFIXES.payment_setup_session).primaryKey(),
    type: typeName(PAYMENT_SETUP_SESSION_TYPES, { module: 'Spree::PaymentSetupSessions' }),
    status: varchar({ enum: PAYMENT_SETUP_SESSION_STATUSES })
      .$type<PaymentSetupSessionStatus>()
      .notNull()
      .default('pending'),
    customerId: prefixedId(ID_PREFIXES.customer),
    paymentMethodId: prefixedId(ID_PREFIXES.payment_method).notNull(),
    paymentSourceType: typeName<'credit_card' | 'payment_source'>(),
    paymentSourceId: polymorphicId(['credit_card', 'payment_source']),
    externalId: varchar(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.customerId),
    index().on(t.deletedAt),
    uniqueIndex().on(t.externalId, t.paymentMethodId),
    index().on(t.paymentMethodId),
    index().on(t.paymentSourceType, t.paymentSourceId),
    index().on(t.status),
    index().on(t.type),
  ],
)

export type PaymentSetupSession = typeof paymentSetupSessions.$inferSelect
export type PaymentSetupSessionId = PaymentSetupSession['id']
