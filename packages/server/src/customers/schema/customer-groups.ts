import { ID_PREFIXES } from '@spree/core'
import { sql } from 'drizzle-orm'
import { index, snakeCase, text, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { polymorphicId, prefixedId, softDelete, timestamps, typeName } from '../../db/columns'

export const customerGroups = snakeCase.table(
  'spree_customer_groups',
  {
    id: prefixedId(ID_PREFIXES.customer_group).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar().notNull(),
    description: text(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.deletedAt),
    index().on(t.storeId),
    uniqueIndex().on(t.storeId, t.name).where(sql`${t.deletedAt} is null`),
  ],
)

export type CustomerGroup = typeof customerGroups.$inferSelect
export type CustomerGroupId = CustomerGroup['id']

export const customerGroupUsers = snakeCase.table(
  'spree_customer_group_users',
  {
    customerGroupId: prefixedId(ID_PREFIXES.customer_group).notNull(),
    customerType: typeName<'customer'>().notNull(),
    customerId: polymorphicId(['customer']).notNull(),
    ...timestamps,
  },
  (t) => [
    index().on(t.customerGroupId),
    uniqueIndex().on(t.customerGroupId, t.customerId, t.customerType),
    index().on(t.customerType, t.customerId),
  ],
)

export type CustomerGroupUser = typeof customerGroupUsers.$inferSelect
