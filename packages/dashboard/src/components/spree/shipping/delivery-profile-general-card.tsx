import { zodResolver } from '@hookform/resolvers/zod'
import type { DeliveryProfile } from '@spree/admin-sdk'
import { Can, mapSpreeErrorsToForm, Subject, useStockLocations } from '@spree/dashboard-core'
import {
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  Field,
  FieldError,
  FieldLabel,
  Input,
} from '@spree/dashboard-ui'
import { SplitIcon } from '@spree/dashboard-ui/icons'
import { useState } from 'react'
import { Controller, useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { useUpdateDeliveryProfile } from '../../../hooks/use-delivery-profiles'
import {
  type DeliveryProfileSettingsValues,
  deliveryProfileSettingsSchema,
  deliveryProfileSettingsToParams,
} from '../../../schemas/delivery-profile'
import { DeliveryOriginGroupDialog } from './delivery-origin-group-dialog'
import { StockLocationScopeField } from './stock-location-scope-field'

/** The profile's name and the stock locations it ships from. */
export function DeliveryProfileGeneralCard({ profile }: { profile: DeliveryProfile }) {
  const { t } = useTranslation()
  const updateMutation = useUpdateDeliveryProfile(profile.id)
  const { data: stockLocations } = useStockLocations()
  const [splitting, setSplitting] = useState(false)

  const initial: DeliveryProfileSettingsValues = {
    name: profile.name,
    scope: profile.stock_location_ids.length === 0 ? 'all' : 'selected',
    stock_location_ids: profile.stock_location_ids,
  }

  const form = useForm<DeliveryProfileSettingsValues>({
    resolver: zodResolver(deliveryProfileSettingsSchema),
    defaultValues: initial,
    values: initial,
    resetOptions: { keepDirtyValues: true },
  })

  const scope = form.watch('scope')
  const { errors } = form.formState

  async function onSubmit(values: DeliveryProfileSettingsValues) {
    try {
      await updateMutation.mutateAsync(deliveryProfileSettingsToParams(values))
      form.reset(values)
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.delivery_profiles.detail.general_title')}</CardTitle>
      </CardHeader>
      <CardContent className="flex flex-col gap-5">
        {errors.root?.message && (
          <p className="text-base text-destructive" role="alert">
            {errors.root.message}
          </p>
        )}
        <Field>
          <FieldLabel htmlFor="profile-name">{t('admin.fields.name.label')}</FieldLabel>
          <Input
            id="profile-name"
            aria-invalid={!!errors.name || undefined}
            {...form.register('name')}
          />
          <FieldError errors={[errors.name]} />
        </Field>

        <Field>
          <FieldLabel>{t('admin.delivery_profiles.detail.origins_title')}</FieldLabel>
          <Controller
            name="stock_location_ids"
            control={form.control}
            render={({ field }) => (
              <StockLocationScopeField
                idPrefix="origins"
                scope={scope}
                onScopeChange={(next) => {
                  form.setValue('scope', next, { shouldDirty: true })
                  if (next === 'all') field.onChange([])
                }}
                locations={stockLocations?.data ?? []}
                selectedIds={field.value}
                onSelectedIdsChange={field.onChange}
                allLabel={t('admin.delivery_profiles.all_locations')}
                selectedLabel={t('admin.delivery_profiles.selected_locations')}
                emptyLabel={t('admin.delivery_profiles.detail.no_stock_locations')}
              />
            )}
          />
        </Field>

        <Can I="update" a={Subject.DeliveryProfile}>
          <div className="flex flex-wrap items-center justify-between gap-2">
            {/* A digital profile ships from nowhere, so it has no origins to split. */}
            {!profile.digital && (
              <Button
                type="button"
                variant="ghost"
                size="sm"
                className="-ms-3"
                onClick={() => setSplitting(true)}
              >
                <SplitIcon className="size-4" />
                {t('admin.delivery_origin_groups.split_cta')}
              </Button>
            )}
            <Button
              type="button"
              size="sm"
              onClick={form.handleSubmit(onSubmit)}
              disabled={form.formState.isSubmitting || !form.formState.isDirty}
            >
              {form.formState.isSubmitting ? t('admin.actions.saving') : t('admin.actions.save')}
            </Button>
          </div>
        </Can>
      </CardContent>

      {splitting && (
        <DeliveryOriginGroupDialog
          deliveryProfileId={profile.id}
          open
          onOpenChange={(open) => !open && setSplitting(false)}
        />
      )}
    </Card>
  )
}
