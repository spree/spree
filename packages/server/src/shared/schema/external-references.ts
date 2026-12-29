import { ID_PREFIXES } from '@spree/core'
import { index, snakeCase, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { metadata, polymorphicId, prefixedId, timestamps, typeName } from '../../db/columns'

/** The records Spree lets an external reference belong to. */
const RESOURCE_TYPES = [
  'business_entity',
  'category',
  'company',
  'fulfillment',
  'invoice',
  'line_item',
  'media',
  'order',
  'payment',
  'product',
  'return',
  'seller',
  'stock_level',
  'stock_location',
  'variant',
] as const

/** The id a record has in another system, such as an ERP. */
export const externalReferences = snakeCase.table(
  'spree_external_references',
  {
    id: prefixedId(ID_PREFIXES.external_reference).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    resourceType: typeName<(typeof RESOURCE_TYPES)[number]>().notNull(),
    resourceId: polymorphicId(RESOURCE_TYPES).notNull(),
    /** The other system's key, in lower case: `erp`. */
    system: varchar().notNull(),
    externalId: varchar().notNull(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.resourceType, t.resourceId),
    uniqueIndex().on(t.storeId, t.system, t.resourceType, t.externalId),
    uniqueIndex().on(t.storeId, t.system, t.resourceType, t.resourceId),
  ],
)

export type ExternalReference = typeof externalReferences.$inferSelect
export type ExternalReferenceId = ExternalReference['id']
