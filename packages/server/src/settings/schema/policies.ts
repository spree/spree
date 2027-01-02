import { ID_PREFIXES } from '@spree/core'
import { index, snakeCase, text, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import {
  polymorphicId,
  prefixedId,
  timestamps,
  translationColumns,
  typeName,
} from '../../db/columns'

export const policies = snakeCase.table(
  'spree_policies',
  {
    id: prefixedId(ID_PREFIXES.policy).primaryKey(),
    name: varchar(),
    slug: varchar().notNull(),
    ownerType: typeName<'seller' | 'store'>(),
    ownerId: polymorphicId(['seller', 'store']),
    body: text(),
    ...timestamps,
  },
  (t) => [uniqueIndex().on(t.ownerId, t.ownerType, t.slug), index().on(t.ownerType, t.ownerId)],
)

export type Policy = typeof policies.$inferSelect
export type PolicyId = Policy['id']

/** The text of a policy in one language. */
export const policyTranslations = snakeCase.table(
  'spree_policy_translations',
  {
    name: varchar(),
    policyId: prefixedId(ID_PREFIXES.policy, 'spree_policy_id').notNull(),
    body: text(),
    ...translationColumns,
  },
  (t) => [index().on(t.policyId), uniqueIndex().on(t.policyId, t.locale)],
)

export type PolicyTranslation = typeof policyTranslations.$inferSelect
