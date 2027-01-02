import type * as React from 'react'
import type { Control, FieldValues, Path } from 'react-hook-form'
import { Controller } from 'react-hook-form'
import { Card, CardHeader, CardTitle } from '../../ui/card'
import { Field } from '../../ui/field'
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '../../ui/select'
import { CardSections } from '../card-sections'

export type StatusOption = { value: string; label: string }

/**
 * The product's status, chosen from whatever the caller allows.
 *
 * The options are a prop rather than a constant because the two dashboards
 * offer different ones: an operator publishes directly, while a seller submits
 * for review and can only take a listing back down. Headless, so the labels
 * arrive translated.
 */
export function StatusCard<TFieldValues extends FieldValues>({
  control,
  name,
  title,
  icon,
  label,
  options,
  disabled,
  description,
  actions,
  children,
}: {
  control: Control<TFieldValues>
  name: Path<TFieldValues>
  title: string
  icon?: React.ReactNode
  label: string
  options: StatusOption[]
  disabled?: boolean
  description?: string
  /**
   * Rendered under the field. The moves out of a status this picker cannot
   * assign live here — a review decision is a mutation, which the panel owns
   * rather than the design system.
   */
  actions?: React.ReactNode
  /** Further `CardSection`s, for what else decides where the product shows. */
  children?: React.ReactNode
}) {
  return (
    <Card>
      <CardHeader>
        <CardTitle>
          {icon}
          {title}
        </CardTitle>
      </CardHeader>
      <CardSections>
        <section className="flex flex-col gap-4">
          <Field>
            <Controller
              name={name}
              control={control}
              render={({ field }) => (
                <Select
                  items={options as never}
                  value={field.value}
                  onValueChange={field.onChange}
                  disabled={disabled}
                >
                  <SelectTrigger className="w-full" aria-label={label}>
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    {options.map((option) => (
                      <SelectItem key={option.value} value={option.value}>
                        {option.label}
                      </SelectItem>
                    ))}
                  </SelectContent>
                </Select>
              )}
            />
            {description && <p className="text-muted-foreground text-base">{description}</p>}
          </Field>
          {actions && <div className="flex flex-wrap gap-2">{actions}</div>}
        </section>
        {children}
      </CardSections>
    </Card>
  )
}
