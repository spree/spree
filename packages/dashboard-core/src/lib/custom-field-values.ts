import i18n from 'i18next'
import { formatStoreDate, formatStoreDateTime } from './formatters'

/** No value to store: the API removes the field rather than saving it. */
export function isBlankCustomFieldValue(value: unknown) {
  return (
    value == null ||
    (typeof value === 'string' && value.trim() === '') ||
    (Array.isArray(value) && value.length === 0)
  )
}

/**
 * A stored custom field value as read-only text, in the store's time zone.
 * `choiceLabel` names a chosen value; without the field's definition at hand,
 * the value shows as stored.
 */
export function formatCustomFieldValue(
  value: unknown,
  fieldType: string,
  timezone: string,
  choiceLabel: (choice: unknown) => string = String,
): string {
  const empty = i18n.t('admin.common.empty_value')
  if (isBlankCustomFieldValue(value)) return empty

  switch (fieldType) {
    case 'boolean':
      return i18n.t(value ? 'admin.common.yes' : 'admin.common.no')
    case 'rich_text': {
      // Plain-text preview of HTML. DOMParser handles nested/malformed tags
      // correctly — a single-pass regex strip can leak tags via patterns like
      // `<scr<script>ipt>` (CodeQL js/incomplete-multi-character-sanitization).
      const text = new DOMParser().parseFromString(String(value), 'text/html').body.textContent
      return text?.trim() || empty
    }
    case 'json':
      return typeof value === 'string' ? value : JSON.stringify(value)
    case 'date':
      // A calendar day: format it as written, never shifted into a zone.
      return formatStoreDate(`${value}T00:00:00Z`, 'UTC')
    case 'date_time':
      return formatStoreDateTime(String(value), timezone)
    case 'choice':
      return (Array.isArray(value) ? value : [value]).map(choiceLabel).join(', ')
    default:
      return String(value)
  }
}

/**
 * A custom field value as an API returns it, as read-only text. A choice
 * shows its labels from `display_value`, since the field carries no
 * definition to look them up in.
 */
export function formatCustomFieldDisplayValue(
  field: { value: unknown; field_type: string; display_value: string },
  timezone: string,
): string {
  if (field.field_type === 'choice' && !isBlankCustomFieldValue(field.value)) {
    return field.display_value
  }
  return formatCustomFieldValue(field.value, field.field_type, timezone)
}

/**
 * What a custom field's input and rule check read of the field. The Admin
 * API's definition and the Seller API's requirement field both fit as they
 * come, so neither needs mapping.
 */
export interface CustomFieldRules {
  field_type: string
  validations?: {
    required?: boolean
    min?: number | string | null
    max?: number | string | null
    regex?: string | null
    multiple?: boolean
    choices?: { value: string; label: string }[]
  } | null
}

/** What a field type's `min` / `max` rules bound, or null when it takes none. */
export type BoundKind = 'length' | 'number' | 'date' | 'date_time'

export function fieldTypeBoundKind(fieldType: string): BoundKind | null {
  switch (fieldType) {
    case 'short_text':
    case 'long_text':
      return 'length'
    case 'number':
    case 'date':
    case 'date_time':
      return fieldType
    default:
      return null
  }
}

/** A choice's label; a value whose choice was since removed shows raw, as the server keeps it. */
export function choiceLabel(field: CustomFieldRules, choice: unknown): string {
  return (
    field.validations?.choices?.find((option) => option.value === String(choice))?.label ??
    String(choice)
  )
}

/**
 * Checks a value against its field's rules, as the server does when it is
 * written, so a form can show the problem before saving. `required` is
 * checked only when asked: the server leaves it to the forms, and a blank
 * field is not an error until someone tries to save.
 */
export function customFieldValueError(
  field: CustomFieldRules,
  value: unknown,
  { checkRequired = false }: { checkRequired?: boolean } = {},
): string | null {
  const rules = field.validations
  if (!rules) return null
  const message = (key: string, options: Record<string, unknown> = {}) =>
    i18n.t(`admin.components.custom_fields.errors.${key}`, options)

  if (isBlankCustomFieldValue(value)) {
    return checkRequired && rules.required ? message('required') : null
  }

  const { min, max } = rules
  switch (fieldTypeBoundKind(field.field_type)) {
    case 'length': {
      // By characters, as the server counts them, not UTF-16 code units.
      const length = [...String(value).trim()].length
      if (min != null && length < Number(min)) return message('too_short', { count: Number(min) })
      if (max != null && length > Number(max)) return message('too_long', { count: Number(max) })
      return regexMismatch(rules.regex, String(value).trim()) ? message('regex_mismatch') : null
    }
    case 'number': {
      const number = Number(value)
      if (!Number.isFinite(number)) return message('invalid_number')
      if (min != null && number < Number(min)) return message('less_than_min', { min })
      if (max != null && number > Number(max)) return message('greater_than_max', { max })
      return null
    }
    case 'date':
    case 'date_time': {
      // Dates compare as ISO text, date-times as instants.
      const at = (iso: string | number) =>
        field.field_type === 'date' ? String(iso) : Date.parse(String(iso))
      if (Number.isNaN(at(String(value)))) return message('invalid_date_time')
      if (min != null && at(String(value)) < at(min)) return message('before_min', { min })
      if (max != null && at(String(value)) > at(max)) return message('after_max', { max })
      return null
    }
  }

  if (field.field_type === 'choice') {
    const offered = (rules.choices ?? []).map((choice) => choice.value)
    const missing = (Array.isArray(value) ? value : [value]).find(
      (chosen) => !offered.includes(String(chosen)),
    )
    if (missing !== undefined) return message('choice_not_offered', { value: String(missing) })
  }
  return null
}

/**
 * Whether a text value misses the field's pattern. The server checks it with
 * Ruby's engine; a pattern JavaScript cannot read is left to the server.
 */
function regexMismatch(source: string | null | undefined, value: string): boolean {
  if (!source) return false
  try {
    // `m` gives `^` and `$` Ruby's line meaning; the lookarounds stand in for `\A` and `\z`.
    return !new RegExp(`(?<![\\s\\S])(?:${source})(?![\\s\\S])`, 'mu').test(value)
  } catch {
    return false
  }
}

/**
 * The fields a save must refuse. A changed value meets every rule the server
 * checks, plus `required`, which the server leaves to the forms and which
 * only fields on show must meet. A value saved before a rule changed stays as
 * it is until it is edited, as on the server.
 */
export function invalidCustomFieldValues<T extends CustomFieldRules & { id: string }>(
  fields: T[],
  values: Record<string, unknown>,
  isChanged: (field: T) => boolean,
  isShown: (field: T) => boolean,
): T[] {
  return fields.filter((field) =>
    isChanged(field)
      ? customFieldValueError(field, values[field.id], { checkRequired: isShown(field) })
      : isShown(field) && field.validations?.required && isBlankCustomFieldValue(values[field.id]),
  )
}
