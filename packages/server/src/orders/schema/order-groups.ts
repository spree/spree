import { ID_PREFIXES } from '@spree/core'
import { boolean, index, snakeCase, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { metadata, prefixedId, timestamps } from '../../db/columns'

/** One checkout that became several orders, one for each seller. */
export const orderGroups = snakeCase.table(
  'spree_order_groups',
  {
    id: prefixedId(ID_PREFIXES.order_group).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    number: varchar().notNull(),
    customerId: prefixedId(ID_PREFIXES.customer),
    cartId: prefixedId(ID_PREFIXES.cart),
    shipAddressId: prefixedId(ID_PREFIXES.address),
    billAddressId: prefixedId(ID_PREFIXES.address),
    currency: varchar().notNull(),
    email: varchar(),
    confirmationDelivered: boolean().default(false),
    storeOwnerNotificationDelivered: boolean().default(false),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.billAddressId),
    uniqueIndex().on(t.cartId),
    index().on(t.confirmationDelivered),
    index().on(t.customerId),
    uniqueIndex().on(t.number),
    index().on(t.shipAddressId),
    index().on(t.storeId),
    index().on(t.storeId, t.createdAt),
  ],
)

export type OrderGroup = typeof orderGroups.$inferSelect
export type OrderGroupId = OrderGroup['id']
