import type { FeeKind } from '@spree/core'
import { ID_PREFIXES } from '@spree/core'
import { index, snakeCase, varchar } from 'drizzle-orm/pg-core'
import { metadata, money, prefixedId, timestamps } from '../../db/columns'

export const fees = snakeCase.table(
  'spree_fees',
  {
    id: prefixedId(ID_PREFIXES.fee).primaryKey(),
    label: varchar().notNull(),
    kind: varchar().$type<FeeKind>().notNull(),
    cartId: prefixedId(ID_PREFIXES.cart),
    orderId: prefixedId(ID_PREFIXES.order),
    lineItemId: prefixedId(ID_PREFIXES.line_item),
    fulfillmentId: prefixedId(ID_PREFIXES.fulfillment),
    amount: money().notNull(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.cartId),
    index().on(t.fulfillmentId),
    index().on(t.lineItemId),
    index().on(t.orderId, t.kind),
  ],
)

export type Fee = typeof fees.$inferSelect
export type FeeId = Fee['id']
