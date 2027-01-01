import type { AddressOwnerType } from '@spree/core'
import { ID_PREFIXES } from '@spree/core'
import { boolean, index, numeric, snakeCase, varchar } from 'drizzle-orm/pg-core'
import {
  metadata,
  polymorphicId,
  prefixedId,
  softDelete,
  timestamps,
  typeName,
} from '../../db/columns'

export const addresses = snakeCase.table(
  'spree_addresses',
  {
    id: prefixedId(ID_PREFIXES.address).primaryKey(),
    ownerType: typeName<AddressOwnerType>(),
    ownerId: polymorphicId(['customer', 'company']),
    label: varchar(),
    firstName: varchar(),
    lastName: varchar(),
    company: varchar(),
    address1: varchar(),
    address2: varchar(),
    city: varchar(),
    postalCode: varchar(),
    stateName: varchar(),
    stateCode: varchar(),
    countryCode: varchar(),
    phone: varchar(),
    alternativePhone: varchar(),
    latitude: numeric(),
    longitude: numeric(),
    quickCheckout: boolean().default(false),
    metadata: metadata(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.countryCode),
    index().on(t.deletedAt),
    index().on(t.firstName),
    index().on(t.lastName),
    index().on(t.ownerType, t.ownerId),
    index().on(t.quickCheckout),
  ],
)

export type Address = typeof addresses.$inferSelect
export type AddressId = Address['id']
