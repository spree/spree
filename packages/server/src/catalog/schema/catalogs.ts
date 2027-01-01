import { ID_PREFIXES } from '@spree/core'
import { boolean, index, integer, snakeCase, text, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import {
  metadata,
  money,
  polymorphicId,
  prefixedId,
  softDelete,
  timestamps,
  typeName,
} from '../../db/columns'

export const catalogs = snakeCase.table(
  'spree_catalogs',
  {
    id: prefixedId(ID_PREFIXES.catalog).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar().notNull(),
    active: boolean().notNull().default(false),
    position: integer(),
    description: text(),
    minimumOrderQuantity: integer(),
    orderMultiple: integer(),
    metadata: metadata(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [index().on(t.deletedAt), index().on(t.storeId)],
)

export type Catalog = typeof catalogs.$inferSelect
export type CatalogId = Catalog['id']

export const catalogAssignments = snakeCase.table(
  'spree_catalog_assignments',
  {
    id: prefixedId(ID_PREFIXES.catalog_assignment).primaryKey(),
    catalogId: prefixedId(ID_PREFIXES.catalog).notNull(),
    assignableType: typeName<'company' | 'customer_group'>().notNull(),
    assignableId: polymorphicId(['company', 'customer_group']).notNull(),
    ...timestamps,
  },
  (t) => [
    index().on(t.assignableType, t.assignableId),
    index().on(t.catalogId),
    uniqueIndex().on(t.catalogId, t.assignableType, t.assignableId),
  ],
)

export type CatalogAssignment = typeof catalogAssignments.$inferSelect
export type CatalogAssignmentId = CatalogAssignment['id']

export const catalogProducts = snakeCase.table(
  'spree_catalog_products',
  {
    id: prefixedId(ID_PREFIXES.catalog_product).primaryKey(),
    catalogId: prefixedId(ID_PREFIXES.catalog).notNull(),
    productId: prefixedId(ID_PREFIXES.product).notNull(),
    ...timestamps,
  },
  (t) => [
    index().on(t.catalogId),
    uniqueIndex().on(t.catalogId, t.productId),
    index().on(t.productId),
  ],
)

export type CatalogProduct = typeof catalogProducts.$inferSelect
export type CatalogProductId = CatalogProduct['id']

export const catalogOrderMinimums = snakeCase.table(
  'spree_catalog_order_minimums',
  {
    id: prefixedId(ID_PREFIXES.catalog_order_minimum).primaryKey(),
    catalogId: prefixedId(ID_PREFIXES.catalog).notNull(),
    currency: varchar().notNull(),
    amount: money().notNull().default('0'),
    ...timestamps,
  },
  (t) => [uniqueIndex().on(t.catalogId, t.currency)],
)

export type CatalogOrderMinimum = typeof catalogOrderMinimums.$inferSelect
export type CatalogOrderMinimumId = CatalogOrderMinimum['id']

/** How many of a variant the buyers of a catalog may order. */
export const catalogQuantityRules = snakeCase.table(
  'spree_catalog_quantity_rules',
  {
    id: prefixedId(ID_PREFIXES.catalog_quantity_rule).primaryKey(),
    catalogId: prefixedId(ID_PREFIXES.catalog).notNull(),
    variantId: prefixedId(ID_PREFIXES.variant).notNull(),
    minimumOrderQuantity: integer(),
    orderMultiple: integer(),
    ...timestamps,
  },
  (t) => [uniqueIndex().on(t.catalogId, t.variantId), index().on(t.variantId)],
)

export type CatalogQuantityRule = typeof catalogQuantityRules.$inferSelect
export type CatalogQuantityRuleId = CatalogQuantityRule['id']
