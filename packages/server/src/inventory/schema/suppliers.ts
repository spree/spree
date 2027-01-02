import { ID_PREFIXES } from '@spree/core'
import { index, snakeCase, text, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { metadata, prefixedId, softDelete, timestamps } from '../../db/columns'

export const suppliers = snakeCase.table(
  'spree_suppliers',
  {
    id: prefixedId(ID_PREFIXES.supplier).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar().notNull(),
    contactName: varchar(),
    email: varchar(),
    phone: varchar(),
    notes: text(),
    address1: varchar(),
    address2: varchar(),
    city: varchar(),
    stateName: varchar(),
    stateCode: varchar(),
    countryCode: varchar(),
    postalCode: varchar(),
    metadata: metadata(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [index().on(t.deletedAt), index().on(t.storeId), uniqueIndex().on(t.storeId, t.name)],
)

export type Supplier = typeof suppliers.$inferSelect
export type SupplierId = Supplier['id']
