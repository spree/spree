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
import { useAllMarkets } from '../../hooks/use-markets'
import type { DataFeedFormValues } from '../../schemas/data-feed'

/** `singleMarket` is for a feed type that covers one market, which the merchant picks. */
export function DataFeedFormFields({
  form,
  singleMarket,
}: {
  form: UseFormReturn<DataFeedFormValues>
  singleMarket: boolean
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

      {singleMarket && <MarketField form={form} />}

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

function MarketField({ form }: { form: UseFormReturn<DataFeedFormValues> }) {
  const { t } = useTranslation()
  const { markets } = useAllMarkets()
  const error = form.formState.errors.market_id
  const options = markets.map((market) => ({ value: market.id, label: market.name }))

  return (
    <Field data-invalid={!!error || undefined}>
      <FieldLabel htmlFor="data-feed-market">
        {t('admin.fields.data_feed.market_id.label')}
      </FieldLabel>
      <Controller
        name="market_id"
        control={form.control}
        render={({ field }) => (
          <Select items={options} value={field.value} onValueChange={field.onChange}>
            <SelectTrigger
              id="data-feed-market"
              className="w-full"
              aria-invalid={!!error || undefined}
            >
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
      <FieldDescription>{t('admin.fields.data_feed.market_id.help')}</FieldDescription>
      <FieldError errors={[error]} />
    </Field>
  )
}
