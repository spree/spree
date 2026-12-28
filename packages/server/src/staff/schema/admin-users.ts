import { ID_PREFIXES } from '@spree/core'
import { snakeCase, timestamp, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { prefixedId, timestamps } from '../../db/columns'

/**
 * Staff and the users of sellers. An app that replaced the staff model with
 * `Spree.admin_user_class` declares its own table to read the other one.
 */
export const adminUsers = snakeCase.table(
  'spree_admin_users',
  {
    id: prefixedId(ID_PREFIXES.admin_user).primaryKey(),
    email: varchar().notNull(),
    firstName: varchar(),
    lastName: varchar(),
    selectedLocale: varchar(),
    /** A deactivated user can no longer sign in. */
    deactivatedAt: timestamp(),
    lastActiveAt: timestamp(),
    ...timestamps,
  },
  (t) => [uniqueIndex().on(t.email)],
)

export type AdminUser = typeof adminUsers.$inferSelect
export type AdminUserId = AdminUser['id']
