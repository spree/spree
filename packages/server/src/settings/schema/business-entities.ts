import { ID_PREFIXES } from '@spree/core'
import { boolean, index, snakeCase, varchar } from 'drizzle-orm/pg-core'
import { metadata, prefixedId, timestamps } from '../../db/columns'
import { preferences } from '../../db/preferences'
import {
  BUSINESS_ENTITY_PREFERENCES,
  type BusinessEntityPreferences,
} from './preferences.generated'

export const businessEntities = snakeCase.table(
  'spree_business_entities',
  {
    id: prefixedId(ID_PREFIXES.business_entity).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar().notNull(),
    addressId: prefixedId(ID_PREFIXES.address),
    registrationNumber: varchar(),
    default: boolean().notNull(),
    preferences: preferences<BusinessEntityPreferences>(BUSINESS_ENTITY_PREFERENCES),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [index().on(t.addressId), index().on(t.storeId, t.default)],
)

export type BusinessEntity = typeof businessEntities.$inferSelect
export type BusinessEntityId = BusinessEntity['id']
