import type {
  CustomFieldDefinition,
  CustomFieldDefinitionCreateParams,
  CustomFieldDefinitionUpdateParams,
  CustomFieldValidationsParams,
} from '@spree/admin-sdk'
import {
  choiceLabel,
  fieldTypeBoundKind,
  formatCustomFieldValue as formatCoreCustomFieldValue,
  i18n,
  isBlankCustomFieldValue,
} from '@spree/dashboard-core'
import { requiredMessage } from '@spree/dashboard-ui'
import { z } from 'zod/v4'

// Mirrors `Spree::CustomField::FIELD_TYPE_TOKENS` on the backend. Keep in sync
// with the typelized `field_type` union on `CustomFieldDefinition`. Labels
// come from i18n via `fieldTypeLabel()` below.
export const FIELD_TYPES = [
  'short_text',
  'long_text',
  'rich_text',
  'number',
  'boolean',
  'json',
  'date',
  'date_time',
  'choice',
] as const

export type FieldType = (typeof FIELD_TYPES)[number]

/** Field types that may set `searchable: true` (mirrors backend validation). */
export const SEARCHABLE_FIELD_TYPES = [
  'short_text',
  'long_text',
  'number',
  'date',
  'date_time',
  'choice',
] as const

/**
 * Field types that may set `sortable: true` (mirrors backend validation). A
 * choice field that allows several values cannot sort.
 */
export const SORTABLE_FIELD_TYPES = ['short_text', 'number', 'date', 'date_time', 'choice'] as const

/**
 * Field types shoppers may fill in (mirrors backend validation). Which
 * resources take it comes from the server's resource types list.
 */
export const STOREFRONT_WRITABLE_FIELD_TYPES = [
  'short_text',
  'long_text',
  'number',
  'boolean',
  'date',
  'date_time',
  'choice',
] as const

export function fieldTypeSupportsStorefrontWritable(fieldType: string): boolean {
  return (STOREFRONT_WRITABLE_FIELD_TYPES as readonly string[]).includes(fieldType)
}

export function fieldTypeSupportsSearchable(fieldType: string): boolean {
  return (SEARCHABLE_FIELD_TYPES as readonly string[]).includes(fieldType)
}

export function fieldTypeSupportsSortable(fieldType: string): boolean {
  return (SORTABLE_FIELD_TYPES as readonly string[]).includes(fieldType)
}

/** Field types a collection rule can compare, on product definitions only (mirrors backend validation). */
export const COLLECTION_CONDITION_FIELD_TYPES = [
  'short_text',
  'long_text',
  'number',
  'boolean',
] as const

export function supportsCollectionCondition(resourceType: string, fieldType: string): boolean {
  return (
    resourceType === 'product' &&
    (COLLECTION_CONDITION_FIELD_TYPES as readonly string[]).includes(fieldType)
  )
}

export function fieldTypeLabel(value: string): string {
  return i18n.t(`admin.fields.custom_field_definition.field_type.options.${value}`, {
    defaultValue: value,
  })
}

// Owner types whose values merchants can edit in the dashboard: every type
// Spree registers (see `Spree.custom_fields.enabled_resources`). A type an
// application registers itself has no screen here, so the definition picker
// lists it under "Through the API only". A type gains a place here when a
// screen gets the custom fields card.
export const DEFAULT_RESOURCE_TYPES = [
  'product',
  'variant',
  'order',
  'customer',
  'category',
  'collection',
  'option_type',
  'seller',
  'promotion',
  'gift_card',
  'store_credit',
  'stock_transfer',
  'purchase_order',
  'company',
  'payment_method',
  'delivery_method',
  'tax_rate',
  'product_type',
  'media',
  'store',
  'line_item',
  'return',
  'exchange',
  'claim',
  'fulfillment',
  'option_value',
  'supplier',
] as const

export type ResourceType = (typeof DEFAULT_RESOURCE_TYPES)[number] | (string & {})

/**
 * @param fallback shown for an owner the i18n bundle doesn't enumerate
 *   (plugin-defined resource types) — the server's name for it, when known;
 *   otherwise the value is humanized.
 */
export function resourceTypeLabel(value: string, fallback?: string): string {
  return i18n.t(`admin.fields.custom_field_definition.resource_type.options.${value}`, {
    defaultValue:
      fallback ?? value.replace(/_/g, ' ').replace(/^\w/, (letter) => letter.toUpperCase()),
  })
}

// Bounds stay strings in the form ('' = no bound); the server normalizes them.
const validationsSchema = z.object({
  required: z.boolean(),
  min: z.string(),
  max: z.string(),
  regex: z.string(),
  multiple: z.boolean(),
  choices: z.array(z.object({ value: z.string(), label: z.string() })),
})

export const customFieldDefinitionSchema = z
  .object({
    label: z.string().min(1, { error: requiredMessage('custom_field_definition.label') }),
    namespace: z.string().min(1, { error: requiredMessage('custom_field_definition.namespace') }),
    key: z
      .string()
      .min(1, { error: requiredMessage('custom_field_definition.key') })
      .regex(/^[a-z0-9_]+$/i, {
        error: () => i18n.t('admin.fields.custom_field_definition.key.invalid_format'),
      }),
    field_type: z.enum(FIELD_TYPES),
    resource_type: z
      .string()
      .min(1, { error: requiredMessage('custom_field_definition.resource_type') }),
    storefront_visible: z.boolean(),
    storefront_writable: z.boolean(),
    searchable: z.boolean(),
    sortable: z.boolean(),
    collection_condition: z.boolean(),
    validations: validationsSchema,
  })
  .superRefine((values, ctx) => {
    if (values.field_type !== 'choice') return

    const choiceValues = values.validations.choices.map((choice) => choice.value.trim())
    if (choiceValues.length === 0) {
      ctx.addIssue({
        code: 'custom',
        path: ['validations', 'choices'],
        message: i18n.t('admin.fields.custom_field_definition.validations.choices.required'),
      })
    }
    choiceValues.forEach((value, index) => {
      const message = !value
        ? i18n.t('admin.fields.custom_field_definition.validations.choices.value_required')
        : choiceValues.indexOf(value) !== index
          ? i18n.t('admin.fields.custom_field_definition.validations.choices.duplicate')
          : null
      if (message) {
        ctx.addIssue({ code: 'custom', path: ['validations', 'choices', index, 'value'], message })
      }
    })
  })

export type CustomFieldDefinitionFormValues = z.infer<typeof customFieldDefinitionSchema>

export const CUSTOM_FIELD_DEFINITION_DEFAULTS: CustomFieldDefinitionFormValues = {
  label: '',
  namespace: 'custom',
  key: '',
  field_type: 'short_text',
  resource_type: 'product',
  storefront_visible: false,
  storefront_writable: false,
  searchable: false,
  sortable: false,
  collection_condition: false,
  validations: { required: false, min: '', max: '', regex: '', multiple: false, choices: [] },
}

export function customFieldDefinitionToFormValues(
  definition: CustomFieldDefinition,
): CustomFieldDefinitionFormValues {
  const { required, min, max, regex, multiple, choices } = definition.validations
  return {
    label: definition.label,
    namespace: definition.namespace,
    key: definition.key,
    field_type: definition.field_type,
    resource_type: definition.resource_type,
    storefront_visible: definition.storefront_visible,
    storefront_writable: definition.storefront_writable,
    searchable: definition.searchable,
    sortable: definition.sortable,
    collection_condition: definition.collection_condition ?? false,
    validations: {
      required,
      min: min == null ? '' : String(min),
      max: max == null ? '' : String(max),
      regex: regex ?? '',
      multiple,
      choices: choices.map((choice) => ({ ...choice })),
    },
  }
}

// Only the rules that apply to the field type; null when none are set.
function validationsToParams(
  values: CustomFieldDefinitionFormValues,
): CustomFieldValidationsParams | null {
  const { required, min, max, regex, multiple, choices } = values.validations
  const rules: CustomFieldValidationsParams = {}
  if (required) rules.required = true
  const boundKind = fieldTypeBoundKind(values.field_type)
  if (boundKind) {
    if (min.trim()) rules.min = min.trim()
    if (max.trim()) rules.max = max.trim()
  }
  if (boundKind === 'length' && regex.trim()) rules.regex = regex
  if (values.field_type === 'choice') {
    rules.choices = choices.map((choice) => ({
      value: choice.value.trim(),
      label: choice.label.trim() || undefined,
    }))
    if (multiple) rules.multiple = true
  }
  return Object.keys(rules).length > 0 ? rules : null
}

/** No value to store: the API removes the field rather than saving it. */
export const isBlank = isBlankCustomFieldValue

/** A stored value as read-only text, in the store's time zone. */
export function formatCustomFieldValue(
  value: unknown,
  definition: CustomFieldDefinition,
  timezone: string,
): string {
  return formatCoreCustomFieldValue(value, definition.field_type, timezone, (choice) =>
    choiceLabel(definition, choice),
  )
}

export function customFieldDefinitionValuesToCreateParams(
  v: CustomFieldDefinitionFormValues,
): CustomFieldDefinitionCreateParams {
  return {
    label: v.label,
    namespace: v.namespace,
    key: v.key,
    field_type: v.field_type,
    resource_type: v.resource_type,
    storefront_visible: v.storefront_visible,
    storefront_writable: v.storefront_writable,
    searchable: v.searchable,
    sortable: v.sortable,
    collection_condition: v.collection_condition,
    validations: validationsToParams(v),
  }
}

export function customFieldDefinitionValuesToUpdateParams(
  v: CustomFieldDefinitionFormValues,
): CustomFieldDefinitionUpdateParams {
  // `resource_type` and `field_type` are fixed once a definition exists; the
  // API refuses a change with a 422.
  return {
    label: v.label,
    namespace: v.namespace,
    key: v.key,
    storefront_visible: v.storefront_visible,
    storefront_writable: v.storefront_writable,
    searchable: v.searchable,
    sortable: v.sortable,
    collection_condition: v.collection_condition,
    validations: validationsToParams(v),
  }
}
