import { ID_PREFIXES } from '@spree/core'
import {
  boolean,
  index,
  jsonb,
  snakeCase,
  timestamp,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/pg-core'
import { polymorphicId, prefixedId, typeName } from '../../db/columns'

/** What a group of users may do, in the store or for one seller. */
export const roles = snakeCase.table(
  'spree_roles',
  {
    id: prefixedId(ID_PREFIXES.role).primaryKey(),
    name: varchar(),
    description: varchar(),
    mutable: boolean().notNull().default(true),
    permissions: jsonb().$type<string[]>(),
    resourceType: typeName<'seller' | 'store'>().notNull(),
    resourceId: polymorphicId(['seller', 'store']).notNull(),
    createdAt: timestamp(),
    updatedAt: timestamp(),
  },
  (t) => [uniqueIndex().on(t.resourceType, t.resourceId, t.name)],
)

export type Role = typeof roles.$inferSelect
export type RoleId = Role['id']

export const roleUsers = snakeCase.table(
  'spree_role_users',
  {
    roleId: prefixedId(ID_PREFIXES.role),
    invitationId: prefixedId(ID_PREFIXES.invitation),
    userType: typeName<'admin_user' | 'customer'>().notNull(),
    userId: polymorphicId(['admin_user', 'customer']),
    createdAt: timestamp(),
    updatedAt: timestamp(),
  },
  (t) => [
    index().on(t.invitationId),
    index().on(t.roleId),
    index().on(t.userId),
    index().on(t.userType),
    uniqueIndex().on(t.userType, t.userId, t.roleId),
  ],
)

export type RoleUser = typeof roleUsers.$inferSelect
