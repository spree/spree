import type { CustomField, CustomFieldDefinition } from './schema'

type Json = string | number | boolean | null | Json[] | { [key: string]: Json }

/**
 * The value of a custom field in the form the API returns it: a boolean, the
 * parsed JSON, a list for a choice field that takes several, and otherwise text.
 * A number stays text, as amounts do. Load the field with its definition.
 */
export function customFieldValue(
  field: Pick<CustomField, 'fieldType' | 'value'> & {
    customFieldDefinition: Pick<CustomFieldDefinition, 'validations'> | null
  },
): Json {
  const { fieldType, value } = field
  if (value === null) return null

  switch (fieldType) {
    case 'boolean':
      return value === 'true'
    case 'json': {
      const parsed = parse(value)
      return parsed === undefined ? value : parsed
    }
    case 'choice': {
      const stored = value.startsWith('[') ? parse(value) : undefined
      const chosen = Array.isArray(stored) ? stored : [value]
      return field.customFieldDefinition?.validations?.multiple ? chosen : (chosen[0] ?? null)
    }
    default:
      return value
  }
}

function parse(text: string): Json | undefined {
  try {
    return JSON.parse(text)
  } catch {
    return undefined
  }
}
