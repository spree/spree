import { ID_PREFIXES } from '@spree/core'
import { boolean, index, snakeCase, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { metadata, prefixedId, timestamps } from '../../db/columns'

export const orderCancellationReasons = snakeCase.table(
  'spree_order_cancellation_reasons',
  {
    id: prefixedId(ID_PREFIXES.order_cancellation_reason).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar().notNull(),
    active: boolean().notNull().default(true),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [index().on(t.storeId), uniqueIndex().on(t.storeId, t.name)],
)

export type OrderCancellationReason = typeof orderCancellationReasons.$inferSelect
export type OrderCancellationReasonId = OrderCancellationReason['id']
