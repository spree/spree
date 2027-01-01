import { ID_PREFIXES } from '@spree/core'
import { boolean, index, snakeCase, varchar } from 'drizzle-orm/pg-core'
import type { z } from 'zod'
import { metadata, preferences, prefixedId, timestamps } from '../../db/columns'
import type { businessEntityPreferences } from './preferences.generated'

export const businessEntities = snakeCase.table(
  'spree_business_entities',
  {
    id: prefixedId(ID_PREFIXES.business_entity).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar().notNull(),
    addressId: prefixedId(ID_PREFIXES.address),
    registrationNumber: varchar(),
    default: boolean().notNull().default(false),
    preferences: preferences<z.input<typeof businessEntityPreferences>>(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [index().on(t.addressId), index().on(t.storeId, t.default)],
)

export type BusinessEntity = typeof businessEntities.$inferSelect
export type BusinessEntityId = BusinessEntity['id']
