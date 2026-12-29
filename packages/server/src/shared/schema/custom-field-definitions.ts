import { ID_PREFIXES } from '@spree/core'
import {
  boolean,
  index,
  integer,
  jsonb,
  snakeCase,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/pg-core'
import { prefixedId, timestamps, translationColumns, typeName } from '../../db/columns'

/** The types of custom field Spree has, with the class each is stored as. */
export const CUSTOM_FIELD_TYPES = {
  short_text: 'Spree::CustomFields::ShortText',
  long_text: 'Spree::CustomFields::LongText',
  rich_text: 'Spree::CustomFields::RichText',
  number: 'Spree::CustomFields::Number',
  boolean: 'Spree::CustomFields::Boolean',
  json: 'Spree::CustomFields::Json',
  date: 'Spree::CustomFields::Date',
  date_time: 'Spree::CustomFields::DateTime',
  choice: 'Spree::CustomFields::Choice',
}
export type CustomFieldType = keyof typeof CUSTOM_FIELD_TYPES

/** The rules a value has to follow. Which ones apply depends on the field's type. */
export interface CustomFieldValidations {
  required?: boolean
  /** Characters for text, a number, or an ISO 8601 date or time. */
  min?: number | string
  max?: number | string
  regex?: string
  /** For a choice field: a record can have several of the choices. */
  multiple?: boolean
}

/** A custom field a store has set up for one kind of record. */
export const customFieldDefinitions = snakeCase.table(
  'spree_custom_field_definitions',
  {
    id: prefixedId(ID_PREFIXES.custom_field_definition).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    /** The API joins the two as `namespace.key`. */
    namespace: varchar().notNull(),
    key: varchar().notNull(),
    label: varchar().notNull(),
    fieldType: typeName<CustomFieldType>(CUSTOM_FIELD_TYPES).notNull(),
    resourceType: typeName().notNull(),
    validations: jsonb().$type<CustomFieldValidations>(),
    /** Shoppers can see the field; otherwise only staff can. */
    storefrontVisible: boolean().notNull(),
    storefrontWritable: boolean().notNull(),
    searchable: boolean(),
    sortable: boolean(),
    collectionCondition: boolean().notNull(),
    filterKey: varchar().notNull(),
    ...timestamps,
  },
  (t) => [
    index().on(t.namespace, t.key),
    index().on(t.resourceType),
    index().on(t.storeId),
    uniqueIndex().on(t.storeId, t.resourceType, t.filterKey),
    uniqueIndex().on(t.storeId, t.resourceType, t.namespace, t.key),
  ],
)

export type CustomFieldDefinition = typeof customFieldDefinitions.$inferSelect
export type CustomFieldDefinitionId = CustomFieldDefinition['id']

export const customFieldDefinitionTranslations = snakeCase.table(
  'spree_custom_field_definition_translations',
  {
    customFieldDefinitionId: prefixedId(
      ID_PREFIXES.custom_field_definition,
      'spree_custom_field_definition_id',
    ).notNull(),
    label: varchar(),
    ...translationColumns,
  },
  (t) => [index().on(t.locale), uniqueIndex().on(t.customFieldDefinitionId, t.locale)],
)

export type CustomFieldDefinitionTranslation = typeof customFieldDefinitionTranslations.$inferSelect

/** One of the values a choice field offers. */
export const customFieldChoices = snakeCase.table(
  'spree_custom_field_choices',
  {
    id: prefixedId(ID_PREFIXES.custom_field_choice).primaryKey(),
    customFieldDefinitionId: prefixedId(ID_PREFIXES.custom_field_definition).notNull(),
    value: varchar().notNull(),
    label: varchar(),
    position: integer().notNull(),
    ...timestamps,
  },
  (t) => [index().on(t.customFieldDefinitionId, t.position)],
)

export type CustomFieldChoice = typeof customFieldChoices.$inferSelect
export type CustomFieldChoiceId = CustomFieldChoice['id']

export const customFieldChoiceTranslations = snakeCase.table(
  'spree_custom_field_choice_translations',
  {
    customFieldChoiceId: prefixedId(
      ID_PREFIXES.custom_field_choice,
      'spree_custom_field_choice_id',
    ).notNull(),
    label: varchar(),
    ...translationColumns,
  },
  (t) => [index().on(t.locale), uniqueIndex().on(t.customFieldChoiceId, t.locale)],
)

export type CustomFieldChoiceTranslation = typeof customFieldChoiceTranslations.$inferSelect
