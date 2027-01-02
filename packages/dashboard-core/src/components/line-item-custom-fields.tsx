import { formatCustomFieldDisplayValue } from '../lib/custom-field-values'

/** A line's custom field value as the Admin and Seller APIs return it. */
export type LineItemCustomFieldValue = {
  id: string
  label: string
  field_type: string
  value: unknown
  display_value: string
}

/**
 * What was written on one order line — an engraving, a gift note — shown
 * under the line. Read-only; renders nothing when the line has no values.
 */
export function LineItemCustomFields({
  fields,
  timezone,
}: {
  fields?: LineItemCustomFieldValue[] | null
  timezone: string
}) {
  if (!fields || fields.length === 0) return null

  return (
    <dl className="flex flex-col gap-0.5 text-sm">
      {fields.map((field) => (
        <div key={field.id} className="flex flex-wrap gap-x-1">
          <dt className="text-muted-foreground">{field.label}:</dt>
          <dd className="whitespace-pre-line break-words">
            {formatCustomFieldDisplayValue(field, timezone)}
          </dd>
        </div>
      ))}
    </dl>
  )
}
