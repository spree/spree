import { ID_PREFIXES, INVITATION_STATUSES, type InvitationStatus } from '@spree/core'
import { index, snakeCase, timestamp, varchar } from 'drizzle-orm/pg-core'
import { polymorphicId, prefixedId, softDelete, timestamps, typeName } from '../../db/columns'

export const invitations = snakeCase.table(
  'spree_invitations',
  {
    id: prefixedId(ID_PREFIXES.invitation).primaryKey(),
    status: varchar({ enum: INVITATION_STATUSES })
      .$type<InvitationStatus>()
      .notNull()
      .default('pending'),
    roleId: prefixedId(ID_PREFIXES.role).notNull(),
    email: varchar().notNull(),
    resourceType: typeName<'seller' | 'store'>().notNull(),
    resourceId: polymorphicId(['seller', 'store']).notNull(),
    inviterType: typeName<'admin_user' | 'customer'>().notNull(),
    inviterId: polymorphicId(['admin_user', 'customer']).notNull(),
    inviteeType: typeName<'admin_user' | 'customer'>(),
    inviteeId: polymorphicId(['admin_user', 'customer']),
    acceptedAt: timestamp(),
    expiresAt: timestamp(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.deletedAt),
    index().on(t.email),
    index().on(t.expiresAt),
    index().on(t.inviteeType, t.inviteeId),
    index().on(t.inviterType, t.inviterId),
    index().on(t.resourceType, t.resourceId),
    index().on(t.roleId),
    index().on(t.status),
  ],
)

export type Invitation = typeof invitations.$inferSelect
export type InvitationId = Invitation['id']
