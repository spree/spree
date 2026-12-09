/**
 * Hand-written types for the translation matrix endpoints. Their payload is
 * computed per record, so it is not part of the generated type set.
 */

import type { LocaleCode } from '@spree/sdk-core'
import type TranslationCoverage from './generated/TranslationCoverage'

/** Content kind of a translatable field, driving generic editor rendering. */
export type TranslatableFieldType = 'string' | 'html'

/** A translatable field with its source (default-locale) value. */
export interface TranslatableField {
  key: string
  type: TranslatableFieldType
  source: string | null
  /**
   * What to call the row, where the record names it: a custom field's value
   * carries its field's label. Absent for fields named by their key.
   */
  label?: string
}

/**
 * Translated values for one locale: a map of field key to value, plus a
 * computed completeness counter. A field absent or null has no translation.
 */
export interface LocaleTranslations {
  translated_field_count: number
  [field: string]: string | number | null
}

/** Full translation matrix for a single resource (the dedicated endpoint). */
export interface ResourceTranslations {
  resource_type: string
  resource_id: string
  default_locale: LocaleCode
  supported_locales: LocaleCode[]
  fields: TranslatableField[]
  translations: Partial<Record<LocaleCode, LocaleTranslations>>
  /**
   * Records translated with the parent, so an editor fetches them in one
   * read: an option type's values, a custom field definition's choices, and
   * the text custom fields shoppers see on the record. Writes stay flat via
   * the batch endpoint.
   */
  children?: ResourceTranslationsNode[]
}

/** A nested translation node (parent or child) — same shape minus locale meta. */
export interface ResourceTranslationsNode {
  resource_type: string
  resource_id: string
  fields: TranslatableField[]
  translations: Partial<Record<LocaleCode, LocaleTranslations>>
  children?: ResourceTranslationsNode[]
}

/** Upsert payload: locale => { field => value }. null deletes a cell. */
export type TranslationsUpsertParams = Partial<Record<LocaleCode, Record<string, string | null>>>

/** One entry in a batch translation upsert. */
export interface TranslationBatchEntry {
  resource_type: string
  resource_id: string
  values: TranslationsUpsertParams
}

/** How much of one locale is translated across a whole resource type. */
export type TranslationCoverageRow = TranslationCoverage['coverage'][number]

/** One record in the coverage grid, with how many of its fields are translated per locale. */
export type TranslationCoverageRecord = TranslationCoverage['records'][number]
