import {
  Field,
  FieldDescription,
  FieldError,
  FieldGroup,
  FieldLabel,
  Input,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
  Switch,
} from '@spree/dashboard-ui'
import { Controller, type UseFormReturn } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { useDataFeedTypes } from '../../hooks/use-data-feeds'
import type { DataFeedFormValues } from '../../schemas/data-feed'

/** The fields of the create and edit sheets. A feed's type is set once, on create. */
export function DataFeedFormFields({
  form,
  creating = false,
}: {
  form: UseFormReturn<DataFeedFormValues>
  creating?: boolean
}) {
  const { t } = useTranslation()
  const { errors } = form.formState

  return (
    <FieldGroup>
      {errors.root?.message && (
        <p className="text-base text-destructive" role="alert">
          {errors.root.message}
        </p>
      )}

      {creating && <TypeField form={form} />}

      <Field data-invalid={!!errors.name || undefined}>
        <FieldLabel htmlFor="data-feed-name">{t('admin.fields.name.label')}</FieldLabel>
        <Input
          id="data-feed-name"
          autoFocus
          placeholder={t('admin.fields.data_feed.name.placeholder')}
          aria-invalid={!!errors.name || undefined}
          {...form.register('name')}
        />
        <FieldError errors={[errors.name]} />
      </Field>

      <Field>
        <FieldLabel htmlFor="data-feed-slug">{t('admin.fields.slug.label')}</FieldLabel>
        <Input
          id="data-feed-slug"
          placeholder={t('admin.fields.data_feed.slug.placeholder')}
          aria-invalid={!!errors.slug || undefined}
          {...form.register('slug')}
        />
        <FieldDescription>
          {creating
            ? t('admin.fields.data_feed.slug.help')
            : t('admin.fields.data_feed.slug.change_help')}
        </FieldDescription>
        <FieldError errors={[errors.slug]} />
      </Field>

      <Field>
        <div className="flex items-start justify-between gap-4">
          <div className="flex flex-col">
            <FieldLabel htmlFor="data-feed-active" className="cursor-pointer">
              {t('admin.fields.active.label')}
            </FieldLabel>
            <FieldDescription>{t('admin.fields.data_feed.active.help')}</FieldDescription>
          </div>
          <Controller
            name="active"
            control={form.control}
            render={({ field }) => (
              <Switch
                id="data-feed-active"
                checked={field.value}
                onCheckedChange={field.onChange}
              />
            )}
          />
        </div>
      </Field>
    </FieldGroup>
  )
}

function TypeField({ form }: { form: UseFormReturn<DataFeedFormValues> }) {
  const { t } = useTranslation()
  const { data } = useDataFeedTypes()
  const items = (data?.data ?? []).map(({ type, label }) => ({ value: type, label }))

  return (
    <Field>
      <FieldLabel htmlFor="data-feed-type">{t('admin.fields.data_feed.type.label')}</FieldLabel>
      <Controller
        name="type"
        control={form.control}
        render={({ field }) => (
          <Select items={items} value={field.value} onValueChange={field.onChange}>
            <SelectTrigger id="data-feed-type">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              {items.map((item) => (
                <SelectItem key={item.value} value={item.value}>
                  {item.label}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        )}
      />
      <FieldError errors={[form.formState.errors.type]} />
    </Field>
  )
}
