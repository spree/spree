import { zodResolver } from '@hookform/resolvers/zod'
import type { TaxRate } from '@spree/admin-sdk'
import {
  Can,
  CountryCombobox,
  extensionFormValues,
  extensionSubmitValues,
  HostFormSlot,
  mapSpreeErrorsToForm,
  RecordMetadataSection,
  StateCombobox,
  Subject,
  useCountryStates,
  usePermissions,
} from '@spree/dashboard-core'
import {
  Button,
  Field,
  FieldDescription,
  FieldError,
  FieldGroup,
  FieldLabel,
  Input,
  InputGroup,
  InputGroupAddon,
  InputGroupInput,
  InputGroupText,
  Pagination,
  RowActions,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
  Sheet,
  SheetContent,
  SheetDescription,
  SheetFooter,
  SheetHeader,
  SheetTitle,
  Switch,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
  useConfirm,
} from '@spree/dashboard-ui'
import { PlusIcon, ReceiptTextIcon } from '@spree/dashboard-ui/icons'
import { createFileRoute, useNavigate } from '@tanstack/react-router'
import { useEffect } from 'react'
import { Controller, type UseFormReturn, useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { z } from 'zod/v4'
import {
  DraftCustomFieldsCard,
  useCustomFieldsDraft,
} from '../../../../../components/spree/custom-fields/custom-fields-inline'
import { JurisdictionLabel } from '../../../../../components/spree/jurisdiction-label'
import { SettingsListCard } from '../../../../../components/spree/settings-list-card'
import { TaxCategoryLabel } from '../../../../../components/spree/tax-category-label'
import { TaxRatesUsageNote } from '../../../../../components/spree/taxes/market-tax-providers'
import { useTaxCategories } from '../../../../../hooks/use-tax-categories'
import {
  useCreateTaxRate,
  useDeleteTaxRate,
  useTaxRate,
  useTaxRates,
  useUpdateTaxRate,
} from '../../../../../hooks/use-tax-rates'
import {
  TAX_RATE_DEFAULTS,
  type TaxRateFormValues,
  taxRateFormSchema,
  taxRateValuesToParams,
} from '../../../../../schemas/tax-rate'

const taxRatesSearchSchema = z.object({
  page: z.coerce.number().int().positive().optional(),
  edit: z.string().optional(),
  new: z.coerce.boolean().optional(),
})

export const Route = createFileRoute('/_authenticated/$storeId/settings/taxes/rates')({
  validateSearch: taxRatesSearchSchema,
  component: TaxRatesPage,
})

function TaxRatesPage() {
  const { t } = useTranslation()
  const search = Route.useSearch()
  const navigate = useNavigate()
  const confirm = useConfirm()
  const deleteMutation = useDeleteTaxRate()
  const { permissions } = usePermissions()
  const { data, isLoading, isError } = useTaxRates({ page: search.page ?? 1 })
  const taxRates = data?.data ?? []

  const editId = search.edit
  const isCreating = !!search.new

  const updateSearch = (patch: Partial<z.infer<typeof taxRatesSearchSchema>>) =>
    navigate({ search: (prev: Record<string, unknown>) => ({ ...prev, ...patch }) as never })

  const closeSheet = () => updateSearch({ edit: undefined, new: undefined })

  async function handleDelete(taxRate: TaxRate) {
    const ok = await confirm({
      title: t('admin.tax_rates.delete_confirm.title'),
      message: t('admin.tax_rates.delete_confirm.message', { name: taxRate.name ?? '' }),
      variant: 'destructive',
      confirmLabel: t('admin.actions.delete'),
    })
    if (!ok) return
    await deleteMutation.mutateAsync(taxRate.id).catch(() => undefined)
  }

  return (
    <>
      <TaxRatesUsageNote />
      <SettingsListCard
        title={t('admin.settings_nav.items.tax_rates')}
        description={t('admin.taxes.rates_help')}
        action={
          <Can I="create" a={Subject.TaxRate}>
            <Button size="sm" onClick={() => updateSearch({ new: true })}>
              <PlusIcon className="size-4" />
              {t('admin.tax_rates.add_cta')}
            </Button>
          </Can>
        }
        isLoading={isLoading}
        isError={isError}
        isEmpty={taxRates.length === 0}
        emptyIcon={<ReceiptTextIcon />}
        emptyTitle={t('admin.tax_rates.empty')}
        footer={
          data?.meta && data.meta.pages > 1 ? (
            <Pagination
              inset
              meta={data.meta}
              onPageChange={(page: number) => updateSearch({ page })}
            />
          ) : undefined
        }
      >
        <Table>
          <TableHeader>
            <TableRow>
              <TableHead>{t('admin.fields.name.label')}</TableHead>
              <TableHead>{t('admin.fields.tax_rate.amount.label')}</TableHead>
              <TableHead>{t('admin.fields.tax_rate.jurisdiction.label')}</TableHead>
              <TableHead>{t('admin.settings_nav.items.tax_categories')}</TableHead>
              <TableHead className="w-12" />
            </TableRow>
          </TableHeader>
          <TableBody>
            {taxRates.map((taxRate) => (
              <TableRow key={taxRate.id}>
                <TableCell>
                  <button
                    type="button"
                    className="text-left font-medium"
                    onClick={() => updateSearch({ edit: taxRate.id })}
                  >
                    {taxRate.name}
                  </button>
                </TableCell>
                <TableCell>
                  {taxRate.rate_percent == null ? '—' : `${taxRate.rate_percent}%`}
                </TableCell>
                <TableCell>
                  <JurisdictionLabel
                    countryCode={taxRate.country_code}
                    stateCode={taxRate.state_code}
                  />
                </TableCell>
                <TableCell>
                  <TaxCategoryLabel id={taxRate.tax_category_id} />
                </TableCell>
                <TableCell>
                  <RowActions
                    actions={[
                      { key: 'edit', onSelect: () => updateSearch({ edit: taxRate.id }) },
                      {
                        key: 'delete',
                        destructive: true,
                        visible: permissions.can('destroy', Subject.TaxRate),
                        disabled: deleteMutation.isPending,
                        onSelect: () => handleDelete(taxRate),
                      },
                    ]}
                  />
                </TableCell>
              </TableRow>
            ))}
          </TableBody>
        </Table>
      </SettingsListCard>

      {isCreating && <CreateTaxRateSheet open onOpenChange={(o) => !o && closeSheet()} />}
      {editId && <EditTaxRateSheet id={editId} open onOpenChange={(o) => !o && closeSheet()} />}
    </>
  )
}

function CreateTaxRateSheet({
  open,
  onOpenChange,
}: {
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const createMutation = useCreateTaxRate()
  const form = useForm<TaxRateFormValues>({
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    resolver: zodResolver(taxRateFormSchema) as any,
    defaultValues: { ...TAX_RATE_DEFAULTS, ...extensionFormValues('tax_rate', null) },
  })

  async function onSubmit(values: TaxRateFormValues) {
    try {
      await createMutation.mutateAsync({
        ...taxRateValuesToParams(values),
        ...extensionSubmitValues('tax_rate', form),
      })
      form.reset(TAX_RATE_DEFAULTS)
      onOpenChange(false)
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  return (
    <Sheet
      open={open}
      onOpenChange={(next) => {
        if (!next) form.reset(TAX_RATE_DEFAULTS)
        onOpenChange(next)
      }}
    >
      <SheetContent>
        <SheetHeader>
          <SheetTitle>{t('admin.pages.settings.tax_rates.add_sheet_title')}</SheetTitle>
          <SheetDescription>{t('admin.tax_rates.create_description')}</SheetDescription>
        </SheetHeader>
        <form onSubmit={form.handleSubmit(onSubmit)} className="flex min-h-0 flex-1 flex-col">
          <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-5">
            <TaxRateFormFields form={form} />
            <HostFormSlot
              form={form}
              name="tax_rate.form_fields"
              context={{ taxRate: undefined, mode: 'new' }}
            />
          </div>
          <SheetFooter>
            <Button
              type="button"
              variant="outline"
              onClick={() => onOpenChange(false)}
              disabled={form.formState.isSubmitting}
            >
              {t('admin.actions.cancel')}
            </Button>
            <Button type="submit" disabled={form.formState.isSubmitting}>
              {form.formState.isSubmitting
                ? t('admin.actions.creating')
                : t('admin.tax_rates.create_label')}
            </Button>
          </SheetFooter>
        </form>
      </SheetContent>
    </Sheet>
  )
}

function EditTaxRateSheet({
  id,
  open,
  onOpenChange,
}: {
  id: string
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const { data: taxRate, isLoading } = useTaxRate(id)
  const updateMutation = useUpdateTaxRate(id)
  const customFields = useCustomFieldsDraft('tax_rate', id)

  const form = useForm<TaxRateFormValues>({
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    resolver: zodResolver(taxRateFormSchema) as any,
    defaultValues: TAX_RATE_DEFAULTS,
  })

  useEffect(() => {
    if (taxRate) {
      form.reset({
        name: taxRate.name,
        rate_percent: taxRate.rate_percent ?? '0',
        tax_category_id: taxRate.tax_category_id ?? '',
        country_code: taxRate.country_code ?? '',
        state_code: taxRate.state_code ?? '',
        show_rate_in_label: taxRate.show_rate_in_label,
        ...extensionFormValues('tax_rate', taxRate),
      })
    }
  }, [taxRate, form])

  async function onSubmit(values: TaxRateFormValues) {
    try {
      // The record saves first and is marked clean, so a retry after a failed
      // custom field save sends only the custom fields.
      const savesRecord = form.formState.isDirty
      if (savesRecord) {
        await updateMutation.mutateAsync({
          ...taxRateValuesToParams(values),
          ...extensionSubmitValues('tax_rate', form),
        })
        form.reset(values)
      }
      if (!(await customFields.save({ announce: !savesRecord }))) return
      onOpenChange(false)
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  return (
    <Sheet open={open} onOpenChange={onOpenChange}>
      <SheetContent>
        <SheetHeader>
          <SheetTitle>
            {taxRate?.name ?? t('admin.pages.settings.tax_rates.edit_sheet_title')}
          </SheetTitle>
          <SheetDescription>{t('admin.tax_rates.edit_description')}</SheetDescription>
        </SheetHeader>
        {isLoading ? (
          <div className="p-5 text-base text-muted-foreground">{t('admin.common.loading')}</div>
        ) : (
          <form onSubmit={form.handleSubmit(onSubmit)} className="flex min-h-0 flex-1 flex-col">
            <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-5">
              <TaxRateFormFields form={form} />
              <HostFormSlot
                form={form}
                name="tax_rate.form_fields"
                context={{ taxRate, mode: 'edit' }}
              />
              <DraftCustomFieldsCard draft={customFields} hideWhenEmpty />
              <RecordMetadataSection metadata={taxRate?.metadata} />
            </div>
            <SheetFooter>
              <Button
                type="button"
                variant="outline"
                onClick={() => onOpenChange(false)}
                disabled={form.formState.isSubmitting}
              >
                {t('admin.actions.cancel')}
              </Button>
              <Button
                type="submit"
                disabled={
                  form.formState.isSubmitting || (!form.formState.isDirty && !customFields.isDirty)
                }
              >
                {form.formState.isSubmitting ? t('admin.actions.saving') : t('admin.actions.save')}
              </Button>
            </SheetFooter>
          </form>
        )}
      </SheetContent>
    </Sheet>
  )
}

function TaxRateFormFields({ form }: { form: UseFormReturn<TaxRateFormValues> }) {
  const { t } = useTranslation()
  const { errors } = form.formState
  const { data: taxCategories } = useTaxCategories({ limit: 100 })
  const countryCode = form.watch('country_code')
  const { states } = useCountryStates(countryCode || null)

  return (
    <FieldGroup>
      {errors.root?.message && (
        <p className="text-base text-destructive" role="alert">
          {errors.root.message}
        </p>
      )}

      <Field>
        <FieldLabel htmlFor="name">{t('admin.fields.name.label')}</FieldLabel>
        <Input
          id="name"
          autoFocus
          placeholder={t('admin.fields.tax_rate.name.placeholder')}
          aria-invalid={!!errors.name || undefined}
          {...form.register('name')}
        />
        <FieldError errors={[errors.name]} />
      </Field>

      <Field>
        <FieldLabel htmlFor="rate_percent">{t('admin.fields.tax_rate.amount.label')}</FieldLabel>
        <InputGroup>
          <InputGroupInput
            id="rate_percent"
            type="number"
            step="any"
            min="0"
            max="100"
            inputMode="decimal"
            aria-invalid={!!errors.rate_percent || undefined}
            {...form.register('rate_percent')}
          />
          <InputGroupAddon align="inline-end">
            <InputGroupText>%</InputGroupText>
          </InputGroupAddon>
        </InputGroup>
        <FieldDescription>{t('admin.fields.tax_rate.amount.help')}</FieldDescription>
        <FieldError errors={[errors.rate_percent]} />
      </Field>

      <Field>
        <FieldLabel htmlFor="tax_category_id">
          {t('admin.fields.tax_rate.tax_category_id.label')}
        </FieldLabel>
        <Controller
          name="tax_category_id"
          control={form.control}
          render={({ field }) => (
            <Select value={field.value} onValueChange={field.onChange}>
              <SelectTrigger id="tax_category_id" aria-invalid={!!errors.tax_category_id}>
                <SelectValue placeholder={t('admin.tax_rates.select_category')}>
                  {(value) =>
                    taxCategories?.data?.find((c) => c.id === value)?.name ?? (value as string)
                  }
                </SelectValue>
              </SelectTrigger>
              <SelectContent>
                {taxCategories?.data?.map((taxCategory) => (
                  <SelectItem key={taxCategory.id} value={taxCategory.id}>
                    {taxCategory.name}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          )}
        />
        <FieldDescription>{t('admin.fields.tax_rate.tax_category_id.help')}</FieldDescription>
        <FieldError errors={[errors.tax_category_id]} />
      </Field>

      <Field>
        <FieldLabel htmlFor="country_code">{t('admin.fields.country.label')}</FieldLabel>
        <Controller
          name="country_code"
          control={form.control}
          render={({ field }) => (
            <CountryCombobox
              id="country_code"
              value={field.value}
              onValueChange={(iso) => {
                field.onChange(iso)
                // The old state belongs to the old country; keeping it would
                // silently narrow the rate to a state that no longer exists.
                form.setValue('state_code', '', { shouldDirty: true })
              }}
              placeholder={t('admin.tax_rates.every_country')}
            />
          )}
        />
        <FieldDescription>{t('admin.fields.tax_rate.country_code.help')}</FieldDescription>
      </Field>

      {countryCode && states.length > 0 && (
        <Field>
          <FieldLabel htmlFor="state_code">{t('admin.fields.state.label')}</FieldLabel>
          <Controller
            name="state_code"
            control={form.control}
            render={({ field }) => (
              <StateCombobox
                id="state_code"
                countryCode={countryCode}
                value={field.value}
                onValueChange={field.onChange}
                states={states}
                placeholder={t('admin.tax_rates.every_state')}
              />
            )}
          />
          <FieldDescription>{t('admin.fields.tax_rate.state_code.help')}</FieldDescription>
        </Field>
      )}

      <Field>
        <div className="flex items-start justify-between gap-4">
          <div className="flex flex-col">
            <FieldLabel htmlFor="show_rate_in_label" className="cursor-pointer">
              {t('admin.fields.tax_rate.show_rate_in_label.label')}
            </FieldLabel>
            <span className="text-xs text-muted-foreground">
              {t('admin.fields.tax_rate.show_rate_in_label.help')}
            </span>
          </div>
          <Controller
            name="show_rate_in_label"
            control={form.control}
            render={({ field }) => (
              <Switch
                id="show_rate_in_label"
                checked={!!field.value}
                onCheckedChange={field.onChange}
              />
            )}
          />
        </div>
      </Field>
    </FieldGroup>
  )
}
