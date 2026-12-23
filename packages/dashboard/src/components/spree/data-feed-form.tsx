import {
  Field,
  FieldDescription,
  FieldError,
  FieldGroup,
  FieldLabel,
  Input,
  Switch,
} from '@spree/dashboard-ui'
import { Controller, type UseFormReturn } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import type { DataFeedFormValues } from '../../schemas/data-feed'

export function DataFeedFormFields({ form }: { form: UseFormReturn<DataFeedFormValues> }) {
  const { t } = useTranslation()
  const { errors } = form.formState

  return (
    <FieldGroup>
      {errors.root?.message && (
        <p className="text-base text-destructive" role="alert">
          {errors.root.message}
        </p>
      )}

      <Field data-invalid={!!errors.slug || undefined}>
        <FieldLabel htmlFor="data-feed-slug">{t('admin.fields.slug.label')}</FieldLabel>
        <Input
          id="data-feed-slug"
          aria-invalid={!!errors.slug || undefined}
          {...form.register('slug')}
        />
        <FieldDescription>{t('admin.fields.data_feed.slug.help')}</FieldDescription>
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
