import { ID_PREFIXES } from '@spree/core'
import {
  boolean,
  index,
  integer,
  snakeCase,
  timestamp,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/pg-core'
import { metadata, prefixedId, timestamps, translationColumns } from '../../db/columns'

export const productTypes = snakeCase.table(
  'spree_product_types',
  {
    id: prefixedId(ID_PREFIXES.product_type).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store),
    name: varchar(),
    deliveryProfileId: prefixedId(ID_PREFIXES.delivery_profile),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [index().on(t.deliveryProfileId), index().on(t.storeId)],
)

export type ProductType = typeof productTypes.$inferSelect
export type ProductTypeId = ProductType['id']

/** The text of a product type in one language. */
export const productTypeTranslations = snakeCase.table(
  'spree_product_type_translations',
  {
    name: varchar(),
    productTypeId: prefixedId(ID_PREFIXES.product_type, 'spree_product_type_id').notNull(),
    ...translationColumns,
  },
  (t) => [index().on(t.locale), uniqueIndex().on(t.productTypeId, t.locale)],
)

export type ProductTypeTranslation = typeof productTypeTranslations.$inferSelect

export const productTypeCategories = snakeCase.table(
  'spree_product_type_categories',
  {
    categoryId: prefixedId(ID_PREFIXES.category),
    productTypeId: prefixedId(ID_PREFIXES.product_type),
    createdAt: timestamp(),
    updatedAt: timestamp(),
  },
  (t) => [index().on(t.categoryId), uniqueIndex().on(t.productTypeId, t.categoryId)],
)

export type ProductTypeCategory = typeof productTypeCategories.$inferSelect

export const productTypeCustomFieldDefinitions = snakeCase.table(
  'spree_product_type_custom_field_definitions',
  {
    productTypeId: prefixedId(ID_PREFIXES.product_type).notNull(),
    customFieldDefinitionId: prefixedId(ID_PREFIXES.custom_field_definition).notNull(),
    required: boolean().notNull().default(false),
    sortOrder: integer().notNull().default(0),
    ...timestamps,
  },
  (t) => [
    index().on(t.customFieldDefinitionId),
    uniqueIndex().on(t.productTypeId, t.customFieldDefinitionId),
  ],
)

export type ProductTypeCustomFieldDefinition = typeof productTypeCustomFieldDefinitions.$inferSelect

export const optionTypeProductTypes = snakeCase.table(
  'spree_option_type_product_types',
  {
    productTypeId: prefixedId(ID_PREFIXES.product_type),
    optionTypeId: prefixedId(ID_PREFIXES.option_type),
    createdAt: timestamp(),
    updatedAt: timestamp(),
  },
  (t) => [index().on(t.optionTypeId), uniqueIndex().on(t.productTypeId, t.optionTypeId)],
)

export type OptionTypeProductType = typeof optionTypeProductTypes.$inferSelect
