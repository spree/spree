/** The namespace the dashboard gives a custom field unless told otherwise. */
const DEFAULT_NAMESPACE = 'custom'

/** A record's custom fields: the record itself, or its `custom_fields` list. */
export type CustomFieldSource<Field> =
  | { custom_fields?: readonly Field[] | null }
  | readonly Field[]
  | null
  | undefined

/**
 * A record's custom field, found by its key.
 *
 * `'properties.material'` names one field. A key without a namespace
 * (`'brand'`) matches that key in any namespace and prefers `custom.brand`,
 * so a lookup keeps working whichever namespace a store filed the field under.
 *
 * Returns `undefined` when the record has no such field, or when its custom
 * fields were not requested with `expand: ['custom_fields']`.
 *
 * @example
 * getCustomField(product, 'brand')?.display_value // 'Acme'
 */
export function getCustomField<Field extends { key: string }>(
  source: CustomFieldSource<Field>,
  key: string,
): Field | undefined {
  const fields: readonly Field[] =
    (Array.isArray(source)
      ? (source as readonly Field[])
      : (source as { custom_fields?: readonly Field[] | null } | null | undefined)
          ?.custom_fields) ?? []

  if (key.includes('.')) return fields.find((field) => field.key === key)

  const suffix = `.${key}`
  return (
    fields.find((field) => field.key === DEFAULT_NAMESPACE + suffix) ??
    fields.find((field) => field.key.endsWith(suffix))
  )
}
