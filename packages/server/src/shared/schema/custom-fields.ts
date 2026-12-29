import { index, snakeCase, text, uniqueIndex } from 'drizzle-orm/pg-core'
import {
  polymorphicId,
  prefixedId,
  timestamps,
  translationColumns,
  typeName,
} from '../../db/columns'
import { CUSTOM_FIELD_TYPES, type CustomFieldType } from './custom-field-definitions'

/** The records Spree lets a custom field belong to, with their id prefixes. */
const RESOURCES = {
  address: 'addr',
  cart: 'cart',
  category: 'ctg',
  claim: 'claim',
  collection: 'coll',
  company: 'comp',
  credit_card: 'card',
  customer: 'cust',
  delivery_method: 'dm',
  exchange: 'exch',
  fulfillment: 'ful',
  gift_card: 'gc',
  line_item: 'li',
  media: 'media',
  newsletter_subscriber: 'sub',
  option_type: 'opt',
  option_value: 'optval',
  order: 'or',
  payment: 'py',
  payment_method: 'pm',
  payment_source: 'psrc',
  product: 'prod',
  product_type: 'pt',
  promotion: 'promo',
  purchase_order: 'po',
  refund: 're',
  return: 'ret',
  seller: 'sel',
  stock_level: 'sl',
  stock_transfer: 'st',
  store: 'store',
  store_credit: 'credit',
  supplier: 'sup',
  tax_rate: 'tax',
  variant: 'variant',
}

/**
 * The value one record has for a custom field. `value` is the stored text; read
 * it with `customFieldValue()`.
 */
export const customFields = snakeCase.table(
  'spree_custom_fields',
  {
    id: prefixedId('cf').primaryKey(),
    fieldType: typeName<CustomFieldType>(CUSTOM_FIELD_TYPES, 'type').notNull(),
    resourceType: typeName<keyof typeof RESOURCES>().notNull(),
    resourceId: polymorphicId(RESOURCES).notNull(),
    customFieldDefinitionId: prefixedId('cfdef').notNull(),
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
    customFieldId: prefixedId('cf', 'spree_custom_field_id').notNull(),
    value: text(),
    ...translationColumns,
  },
  (t) => [index().on(t.locale), uniqueIndex().on(t.customFieldId, t.locale)],
)

export type CustomFieldTranslation = typeof customFieldTranslations.$inferSelect
