import { ID_PREFIXES, OPTION_TYPE_KINDS } from '@spree/core'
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

export const optionTypes = snakeCase.table(
  'spree_option_types',
  {
    id: prefixedId(ID_PREFIXES.option_type).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store),
    name: varchar(),
    label: varchar(),
    kind: varchar({ enum: OPTION_TYPE_KINDS }).notNull().default('dropdown'),
    addedBySellerId: prefixedId(ID_PREFIXES.seller),
    position: integer().notNull().default(0),
    filterable: boolean().notNull().default(true),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.addedBySellerId),
    index().on(t.filterable),
    index().on(t.kind),
    index().on(t.position),
    index().on(t.storeId),
    uniqueIndex().on(t.storeId, t.name),
  ],
)

export type OptionType = typeof optionTypes.$inferSelect
export type OptionTypeId = OptionType['id']

/** The text of an option type in one language. */
export const optionTypeTranslations = snakeCase.table(
  'spree_option_type_translations',
  {
    label: varchar(),
    optionTypeId: prefixedId(ID_PREFIXES.option_type, 'spree_option_type_id')
      .notNull()
      .references(() => optionTypes.id),
    ...translationColumns,
  },
  (t) => [index().on(t.locale), uniqueIndex().on(t.optionTypeId, t.locale)],
)

export type OptionTypeTranslation = typeof optionTypeTranslations.$inferSelect

export const optionValues = snakeCase.table(
  'spree_option_values',
  {
    id: prefixedId(ID_PREFIXES.option_value).primaryKey(),
    name: varchar(),
    label: varchar(),
    optionTypeId: prefixedId(ID_PREFIXES.option_type),
    addedBySellerId: prefixedId(ID_PREFIXES.seller),
    position: integer(),
    colorCode: varchar(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.addedBySellerId),
    index().on(t.name),
    index().on(t.optionTypeId),
    uniqueIndex().on(t.optionTypeId, t.name),
    index().on(t.position),
  ],
)

export type OptionValue = typeof optionValues.$inferSelect
export type OptionValueId = OptionValue['id']

/** The text of an option value in one language. */
export const optionValueTranslations = snakeCase.table(
  'spree_option_value_translations',
  {
    label: varchar(),
    optionValueId: prefixedId(ID_PREFIXES.option_value, 'spree_option_value_id')
      .notNull()
      .references(() => optionValues.id),
    ...translationColumns,
  },
  (t) => [index().on(t.locale), uniqueIndex().on(t.optionValueId, t.locale)],
)

export type OptionValueTranslation = typeof optionValueTranslations.$inferSelect

export const optionValueVariants = snakeCase.table(
  'spree_option_value_variants',
  {
    variantId: prefixedId(ID_PREFIXES.variant),
    optionValueId: prefixedId(ID_PREFIXES.option_value),
    createdAt: timestamp(),
    updatedAt: timestamp(),
  },
  (t) => [
    index().on(t.optionValueId),
    index().on(t.variantId),
    uniqueIndex().on(t.variantId, t.optionValueId),
  ],
)

export type OptionValueVariant = typeof optionValueVariants.$inferSelect

export const productOptionTypes = snakeCase.table(
  'spree_product_option_types',
  {
    productId: prefixedId(ID_PREFIXES.product),
    optionTypeId: prefixedId(ID_PREFIXES.option_type),
    position: integer(),
    ...timestamps,
  },
  (t) => [index().on(t.optionTypeId), index().on(t.position), index().on(t.productId)],
)

export type ProductOptionType = typeof productOptionTypes.$inferSelect
