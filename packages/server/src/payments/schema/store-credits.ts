import { ID_PREFIXES } from '@spree/core'
import { index, snakeCase, text, varchar } from 'drizzle-orm/pg-core'
import {
  ACTOR_TYPES,
  type Actor,
  metadata,
  money,
  polymorphicId,
  prefixedId,
  softDelete,
  timestamps,
  typeName,
} from '../../db/columns'

const ORIGINATOR_TYPES = ['claim', 'exchange', 'gift_card', 'return'] as const

export const storeCredits = snakeCase.table(
  'spree_store_credits',
  {
    id: prefixedId(ID_PREFIXES.store_credit).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store),
    customerId: prefixedId(ID_PREFIXES.customer),
    refundedOrderId: prefixedId(ID_PREFIXES.order),
    createdByType: typeName<Actor>(),
    createdById: polymorphicId(ACTOR_TYPES),
    amount: money().notNull().default('0'),
    amountUsed: money().notNull().default('0'),
    memo: text(),
    currency: varchar(),
    amountAuthorized: money().notNull().default('0'),
    originatorType: typeName<(typeof ORIGINATOR_TYPES)[number]>(),
    originatorId: polymorphicId(ORIGINATOR_TYPES),
    metadata: metadata(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.createdByType, t.createdById),
    index().on(t.customerId),
    index().on(t.deletedAt),
    index().on(t.originatorId, t.originatorType),
    index().on(t.refundedOrderId),
    index().on(t.storeId),
  ],
)

export type StoreCredit = typeof storeCredits.$inferSelect
export type StoreCreditId = StoreCredit['id']

/** One change of a store credit. */
export const storeCreditEvents = snakeCase.table(
  'spree_store_credit_events',
  {
    id: prefixedId(ID_PREFIXES.store_credit_event).primaryKey(),
    storeCreditId: prefixedId(ID_PREFIXES.store_credit).notNull(),
    action: varchar().notNull(),
    amount: money(),
    authorizationCode: varchar().notNull(),
    /** What the customer had left on all their credits after the event. */
    userTotalAmount: money().notNull().default('0'),
    originatorType: typeName<'gift_card' | 'refund'>(),
    originatorId: polymorphicId(['gift_card', 'refund']),
    ...timestamps,
    ...softDelete,
  },
  (t) => [index().on(t.originatorId, t.originatorType), index().on(t.storeCreditId)],
)

export type StoreCreditEvent = typeof storeCreditEvents.$inferSelect
export type StoreCreditEventId = StoreCreditEvent['id']
