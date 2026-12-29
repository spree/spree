import { index, snakeCase, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { metadata, polymorphicId, prefixedId, timestamps, typeName } from '../../db/columns'

/** The records Spree lets an external reference belong to, with their id prefixes. */
const RESOURCES = {
  business_entity: 'bent',
  category: 'ctg',
  company: 'comp',
  fulfillment: 'ful',
  invoice: 'invc',
  line_item: 'li',
  media: 'media',
  order: 'or',
  product: 'prod',
  return: 'ret',
  seller: 'sel',
  stock_level: 'sl',
  stock_location: 'sloc',
  variant: 'variant',
}

/** The id a record has in another system, such as an ERP. */
export const externalReferences = snakeCase.table(
  'spree_external_references',
  {
    id: prefixedId('extref').primaryKey(),
    storeId: prefixedId('store').notNull(),
    resourceType: typeName<keyof typeof RESOURCES>().notNull(),
    resourceId: polymorphicId(RESOURCES).notNull(),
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
