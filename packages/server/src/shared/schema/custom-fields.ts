import { ID_PREFIXES } from '@spree/core'
import { index, snakeCase, text, uniqueIndex } from 'drizzle-orm/pg-core'
import {
  polymorphicId,
  prefixedId,
  timestamps,
  translationColumns,
  typeName,
} from '../../db/columns'
import { CUSTOM_FIELD_TYPES, type CustomFieldType } from './custom-field-definitions'

/** The records Spree lets a custom field belong to. */
const RESOURCE_TYPES = [
  'address',
  'cart',
  'category',
  'claim',
  'collection',
  'company',
  'credit_card',
  'customer',
  'delivery_method',
  'exchange',
  'fulfillment',
  'gift_card',
  'line_item',
  'media',
  'newsletter_subscriber',
  'option_type',
  'option_value',
  'order',
  'payment',
  'payment_method',
  'payment_source',
  'product',
  'product_type',
  'promotion',
  'purchase_order',
  'refund',
  'return',
  'seller',
  'stock_level',
  'stock_transfer',
  'store',
  'store_credit',
  'supplier',
  'tax_rate',
  'variant',
] as const

/**
 * The value one record has for a custom field. `value` is the stored text; read
 * it with `customFieldValue()`.
 */
export const customFields = snakeCase.table(
  'spree_custom_fields',
  {
    id: prefixedId(ID_PREFIXES.custom_field).primaryKey(),
    fieldType: typeName<CustomFieldType>(CUSTOM_FIELD_TYPES, 'type').notNull(),
    resourceType: typeName<(typeof RESOURCE_TYPES)[number]>().notNull(),
    resourceId: polymorphicId(RESOURCE_TYPES).notNull(),
    customFieldDefinitionId: prefixedId(ID_PREFIXES.custom_field_definition).notNull(),
    value: text(),
    ...timestamps,
  },
  (t) => [
    index().on(t.customFieldDefinitionId),
    index().on(t.fieldType),
    index().on(t.resourceType, t.resourceId),
    uniqueIndex().on(t.resourceType, t.resourceId, t.customFieldDefinitionId),
  ],
)

export type CustomField = typeof customFields.$inferSelect
export type CustomFieldId = CustomField['id']

export const customFieldTranslations = snakeCase.table(
  'spree_custom_field_translations',
  {
    customFieldId: prefixedId(ID_PREFIXES.custom_field, 'spree_custom_field_id').notNull(),
    value: text(),
    ...translationColumns,
  },
  (t) => [index().on(t.locale), uniqueIndex().on(t.customFieldId, t.locale)],
)

export type CustomFieldTranslation = typeof customFieldTranslations.$inferSelect
