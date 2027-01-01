import { COMPANY_KINDS, COMPANY_STATUSES, type CompanyStatus, ID_PREFIXES } from '@spree/core'
import {
  boolean,
  index,
  jsonb,
  snakeCase,
  timestamp,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/pg-core'
import { metadata, prefixedId, timestamps } from '../../db/columns'

/** A business customer, or a division of one. */
export const companies = snakeCase.table(
  'spree_companies',
  {
    id: prefixedId(ID_PREFIXES.company).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar().notNull(),
    kind: varchar({ enum: COMPANY_KINDS }).notNull(),
    parentId: prefixedId(ID_PREFIXES.company),
    defaultBillAddressId: prefixedId(ID_PREFIXES.address),
    defaultShipAddressId: prefixedId(ID_PREFIXES.address),
    poNumberRequired: boolean().notNull().default(false),
    /** The customer who registered the company. Null when staff created it. */
    registeredById: prefixedId(ID_PREFIXES.customer),
    status: varchar({ enum: COMPANY_STATUSES }).$type<CompanyStatus>().notNull(),
    /** When the store was emailed that the company waits for review. */
    reviewNotifiedAt: timestamp(),
    /** When staff approved a company whose registrant had yet to confirm their email. */
    approvalEmailPostponedAt: timestamp(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.parentId),
    index().on(t.registeredById),
    index().on(t.status),
    index().on(t.storeId),
  ],
)

export type Company = typeof companies.$inferSelect
export type CompanyId = Company['id']

export const companyMemberships = snakeCase.table(
  'spree_company_memberships',
  {
    id: prefixedId(ID_PREFIXES.company_membership).primaryKey(),
    companyId: prefixedId(ID_PREFIXES.company).notNull(),
    customerId: prefixedId(ID_PREFIXES.customer).notNull(),
    roleId: prefixedId(ID_PREFIXES.company_role).notNull(),
    ...timestamps,
  },
  (t) => [
    index().on(t.companyId),
    uniqueIndex().on(t.companyId, t.customerId),
    index().on(t.customerId),
    index().on(t.roleId),
  ],
)

export type CompanyMembership = typeof companyMemberships.$inferSelect
export type CompanyMembershipId = CompanyMembership['id']

export const companyRoles = snakeCase.table(
  'spree_company_roles',
  {
    id: prefixedId(ID_PREFIXES.company_role).primaryKey(),
    name: varchar().notNull(),
    companyId: prefixedId(ID_PREFIXES.company).notNull(),
    permissions: jsonb().$type<string[]>(),
    ...timestamps,
  },
  (t) => [uniqueIndex().on(t.companyId, t.name)],
)

export type CompanyRole = typeof companyRoles.$inferSelect
export type CompanyRoleId = CompanyRole['id']

export const companyInvitations = snakeCase.table(
  'spree_company_invitations',
  {
    id: prefixedId(ID_PREFIXES.company_invitation).primaryKey(),
    companyId: prefixedId(ID_PREFIXES.company).notNull(),
    inviterId: prefixedId(ID_PREFIXES.customer),
    customerId: prefixedId(ID_PREFIXES.customer),
    roleId: prefixedId(ID_PREFIXES.company_role).notNull(),
    email: varchar().notNull(),
    expiresAt: timestamp().notNull(),
    acceptedAt: timestamp(),
    revokedAt: timestamp(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.companyId),
    index().on(t.companyId, t.email),
    index().on(t.customerId),
    index().on(t.inviterId),
    index().on(t.roleId),
  ],
)

export type CompanyInvitation = typeof companyInvitations.$inferSelect
export type CompanyInvitationId = CompanyInvitation['id']
