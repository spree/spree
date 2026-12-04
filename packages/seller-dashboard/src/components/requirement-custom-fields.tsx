import {
  CustomFieldInput,
  CustomFieldRequiredMarker,
  CustomFieldRowLayout,
  customFieldValueError,
  invalidCustomFieldValues,
  mapSpreeErrorsToForm,
} from '@spree/dashboard-core'
import { Button, FieldLabel } from '@spree/dashboard-ui'
import type { RequirementCustomField } from '@spree/seller-sdk'
import { useMemo, useState } from 'react'
import { Controller, useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { useUpdateProfile } from '../hooks/use-profile'
import { useStoreTimezone } from '../hooks/use-store-timezone'

/** Values keyed by the id of the field's definition. */
type FieldValues = Record<string, unknown>

/**
 * The fields one onboarding requirement asks the seller to fill in, each with
 * the input of its type. They are the seller's own profile data, so they save
 * through the profile like the addresses do, not as a submission.
 */
export function RequirementCustomFields({ fields }: { fields: RequirementCustomField[] }) {
  const { t } = useTranslation()
  const timezone = useStoreTimezone()
  const update = useUpdateProfile()
  // A switch reads "No" before it is answered, and saving records what it
  // shows: otherwise a seller could only answer "No" by switching it on and
  // off again, and the requirement would stay open.
  const unanswered = useMemo(
    () => fields.filter((field) => field.field_type === 'boolean' && field.value == null),
    [fields],
  )
  const saved = useMemo(
    () =>
      Object.fromEntries(
        fields.map((field) => [
          field.id,
          field.value ?? (unanswered.includes(field) ? false : null),
        ]),
      ),
    [fields, unanswered],
  )
  const form = useForm<FieldValues>({ values: saved })
  const { dirtyFields, isDirty, isSubmitting } = form.formState
  // A blank required field says so once a save was refused.
  const [showRequiredErrors, setShowRequiredErrors] = useState(false)

  async function onSubmit(values: FieldValues) {
    const changed = fields.filter((field) => dirtyFields[field.id] || unanswered.includes(field))
    const invalid = invalidCustomFieldValues(
      fields,
      values,
      (field) => changed.includes(field),
      () => true,
    )
    if (invalid.length > 0) {
      setShowRequiredErrors(true)
      return
    }

    try {
      await update.mutateAsync({
        custom_fields: changed.map((field) => ({
          custom_field_definition_id: field.id,
          value: values[field.id],
        })),
      })
      setShowRequiredErrors(false)
      form.reset(values)
    } catch (err) {
      // The server names a refused value by its place in the request.
      mapSpreeErrorsToForm(err, form.setError, {
        fieldAliases: Object.fromEntries(
          changed.map((field, index) => [`custom_fields[${index}].value`, field.id]),
        ),
      })
    }
  }

  return (
    <form onSubmit={form.handleSubmit(onSubmit)} className="flex flex-col gap-3">
      {fields.map((field) => (
        <Controller
          key={field.id}
          control={form.control}
          name={field.id}
          render={({ field: input, fieldState }) => (
            <RequirementCustomFieldRow
              field={field}
              timezone={timezone}
              value={input.value}
              onChange={input.onChange}
              error={
                fieldState.error?.message ??
                customFieldValueError(field, input.value, { checkRequired: showRequiredErrors })
              }
            />
          )}
        />
      ))}
      <div className="flex justify-start">
        <Button type="submit" disabled={(!isDirty && unanswered.length === 0) || isSubmitting}>
          {t('common.save')}
        </Button>
      </div>
    </form>
  )
}

function RequirementCustomFieldRow({
  field,
  timezone,
  value,
  onChange,
  error,
}: {
  field: RequirementCustomField
  timezone: string
  value: unknown
  onChange: (value: unknown) => void
  error?: string | null
}) {
  const { t } = useTranslation()
  const id = `cf-${field.id}`
  const isSwitch = field.field_type === 'boolean'
  const label = (
    <div className="flex items-center gap-1">
      <FieldLabel htmlFor={id} className={isSwitch ? 'cursor-pointer' : undefined}>
        {field.label}
      </FieldLabel>
      {field.validations.required && (
        <CustomFieldRequiredMarker hint={t('admin.common.required')} />
      )}
    </div>
  )
  const input = (
    <CustomFieldInput
      id={id}
      ariaLabel={field.label}
      field={field}
      invalid={!!error}
      value={value}
      onChange={onChange}
      timezone={timezone}
    />
  )
  return (
    <CustomFieldRowLayout label={label} beside={isSwitch} error={error}>
      {input}
    </CustomFieldRowLayout>
  )
}
