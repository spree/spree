import { zodResolver } from '@hookform/resolvers/zod'
import type { Market } from '@spree/admin-sdk'
import {
  ALL_CURRENCY_CODES,
  adminClient,
  Can,
  CountryMultiCombobox,
  CurrencySelect,
  extensionFormValues,
  extensionSubmitValues,
  HostFormSlot,
  LocaleSelect,
  mapSpreeErrorsToForm,
  ResourceTable,
  resourceSearchSchema,
  Subject,
  usePermissions,
  useStore,
} from '@spree/dashboard-core'
import {
  Button,
  Field,
  FieldError,
  FieldGroup,
  FieldLabel,
  Input,
  InputGroup,
  InputGroupAddon,
  InputGroupInput,
  InputGroupText,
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
  useConfirm,
  useRowClickBridge,
} from '@spree/dashboard-ui'
import { PlusIcon } from '@spree/dashboard-ui/icons'
import { useQueryClient } from '@tanstack/react-query'
import { createFileRoute, useNavigate } from '@tanstack/react-router'
import { useEffect, useMemo } from 'react'
import { Controller, type DefaultValues, type UseFormReturn, useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { z } from 'zod/v4'
import { TaxProviderField } from '../../../../components/spree/tax-provider-field'
import { useBusinessEntities } from '../../../../hooks/use-business-entities'
import {
  useCreateMarket,
  useDeleteMarket,
  useMarket,
  useUpdateMarket,
} from '../../../../hooks/use-markets'
import {
  MARKET_DEFAULTS,
  type MarketFormValues,
  marketFormSchema,
  marketValuesToParams,
} from '../../../../schemas/market'
import '../../../../tables/markets'

const marketsSearchSchema = resourceSearchSchema.extend({
  edit: z.string().optional(),
  new: z.coerce.boolean().optional(),
})

export const Route = createFileRoute('/_authenticated/$storeId/settings/markets')({
  validateSearch: marketsSearchSchema,
  component: MarketsPage,
})

function MarketsPage() {
  const { t } = useTranslation()
  const search = Route.useSearch() as z.infer<typeof marketsSearchSchema>
  const navigate = useNavigate()
  const queryClient = useQueryClient()
  const confirm = useConfirm()
  const deleteMutation = useDeleteMarket()
  const { permissions } = usePermissions()

  const editId = search.edit
  const isCreating = !!search.new

  const closeSheet = () =>
    navigate({
      search: (prev: Record<string, unknown>) => {
        const { edit: _e, new: _n, ...rest } = prev
        return rest as never
      },
    })

  const openCreate = () =>
    navigate({ search: (prev: Record<string, unknown>) => ({ ...prev, new: true }) as never })

  const openEdit = (id: string) =>
    navigate({ search: (prev: Record<string, unknown>) => ({ ...prev, edit: id }) as never })

  useRowClickBridge('data-market-id', openEdit)

  async function handleDelete(market: Market) {
    const ok = await confirm({
      title: t('admin.markets.delete_confirm.title'),
      message: t('admin.markets.delete_confirm.message', { name: market.name ?? '' }),
      variant: 'destructive',
      confirmLabel: t('admin.actions.delete'),
    })
    if (!ok) return
    await deleteMutation.mutateAsync(market.id).catch(() => undefined)
  }

  return (
    <>
      <ResourceTable<Market>
        tableKey="markets"
        queryKey="markets"
        queryFn={(params) => adminClient.markets.list(params)}
        searchParams={search}
        rowActions={(market) => (
          <RowActions
            actions={[
              { key: 'edit', onSelect: () => openEdit(market.id) },
              {
                key: 'delete',
                destructive: true,
                visible: permissions.can('destroy', Subject.Market),
                disabled: deleteMutation.isPending,
                onSelect: () => handleDelete(market),
              },
            ]}
          />
        )}
        actions={
          <Can I="create" a={Subject.Market}>
            <Button size="sm" className="h-[2.125rem]" onClick={openCreate}>
              <PlusIcon className="size-4" />
              {t('admin.markets.add_cta')}
            </Button>
          </Can>
        }
        reorder={{
          onReorder: async (id, position) => {
            await adminClient.markets.update(id, { position })
            queryClient.invalidateQueries({ queryKey: ['markets'] })
          },
        }}
      />

      {isCreating && <CreateMarketSheet open onOpenChange={(o) => !o && closeSheet()} />}
      {editId && <EditMarketSheet id={editId} open onOpenChange={(o) => !o && closeSheet()} />}
    </>
  )
}

function CreateMarketSheet({
  open,
  onOpenChange,
}: {
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const createMutation = useCreateMarket()
  const { defaultCurrency, defaultLocale } = useStore()

  // Seed the form with the store defaults so a typical "Europe" / "ROW"
  // setup is mostly pre-filled — the merchant only edits name + countries.
  const initialDefaults: DefaultValues<MarketFormValues> = useMemo(
    () => ({
      ...MARKET_DEFAULTS,
      currency: defaultCurrency,
      default_locale: defaultLocale,
      ...extensionFormValues('market', null),
    }),
    [defaultCurrency, defaultLocale],
  )

  const form = useForm<MarketFormValues>({
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    resolver: zodResolver(marketFormSchema) as any,
    defaultValues: initialDefaults,
  })

  async function onSubmit(values: MarketFormValues) {
    try {
      await createMutation.mutateAsync({
        ...marketValuesToParams(values),
        ...extensionSubmitValues('market', form),
      })
      form.reset(initialDefaults)
      onOpenChange(false)
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  return (
    <Sheet
      open={open}
      onOpenChange={(next) => {
        if (!next) form.reset(initialDefaults)
        onOpenChange(next)
      }}
    >
      <SheetContent>
        <SheetHeader>
          <SheetTitle>{t('admin.pages.settings.markets.add_sheet_title')}</SheetTitle>
          <SheetDescription>{t('admin.markets.create_description')}</SheetDescription>
        </SheetHeader>
        <form onSubmit={form.handleSubmit(onSubmit)} className="flex min-h-0 flex-1 flex-col">
          <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-4">
            <MarketFormFields form={form} />
            <HostFormSlot
              form={form}
              name="market.form_fields"
              context={{ market: undefined, mode: 'new' }}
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
                : t('admin.markets.create_label')}
            </Button>
          </SheetFooter>
        </form>
      </SheetContent>
    </Sheet>
  )
}

function EditMarketSheet({
  id,
  open,
  onOpenChange,
}: {
  id: string
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const { data: market, isLoading } = useMarket(id)
  const updateMutation = useUpdateMarket(id)

  const form = useForm<MarketFormValues>({
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    resolver: zodResolver(marketFormSchema) as any,
    defaultValues: MARKET_DEFAULTS,
  })

  useEffect(() => {
    if (market) {
      form.reset({
        name: market.name,
        currency: market.currency,
        default_locale: market.default_locale,
        supported_locales: market.supported_locales.filter((l) => l !== market.default_locale),
        tax_inclusive: market.tax_inclusive,
        default: market.default,
        country_codes: market.country_codes,
        tax_provider: market.tax_provider ?? '',
        business_entity_id: market.business_entity_id ?? '',
        return_window_days: market.return_window_days,
        withdrawal_period_days: market.withdrawal_period_days,
        ...extensionFormValues('market', market),
      })
    }
  }, [market, form])

  async function onSubmit(values: MarketFormValues) {
    try {
      await updateMutation.mutateAsync({
        ...marketValuesToParams(values),
        ...extensionSubmitValues('market', form),
      })
      form.reset(values)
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
            {market?.name ?? t('admin.pages.settings.markets.edit_sheet_title')}
          </SheetTitle>
          <SheetDescription>{t('admin.markets.edit_description')}</SheetDescription>
        </SheetHeader>
        {isLoading ? (
          <div className="p-4 text-base text-muted-foreground">{t('admin.common.loading')}</div>
        ) : (
          <form onSubmit={form.handleSubmit(onSubmit)} className="flex min-h-0 flex-1 flex-col">
            <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-4">
              <MarketFormFields form={form} />
              <HostFormSlot
                form={form}
                name="market.form_fields"
                context={{ market, mode: 'edit' }}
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
              <Button
                type="submit"
                disabled={form.formState.isSubmitting || !form.formState.isDirty}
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

function MarketDaysField({
  form,
  name,
}: {
  form: UseFormReturn<MarketFormValues>
  name: 'return_window_days' | 'withdrawal_period_days'
}) {
  const { t } = useTranslation()
  const id = `market-${name.replaceAll('_', '-')}`
  const error = form.formState.errors[name]

  return (
    <Field>
      <FieldLabel htmlFor={id}>{t(`admin.fields.market.${name}.label`)}</FieldLabel>
      <Controller
        name={name}
        control={form.control}
        render={({ field }) => (
          <InputGroup>
            <InputGroupInput
              id={id}
              type="number"
              min={1}
              step={1}
              placeholder={t(`admin.fields.market.${name}.placeholder`)}
              aria-invalid={!!error || undefined}
              value={field.value ?? ''}
              onChange={(event) => field.onChange(event.target.value || null)}
              onBlur={field.onBlur}
            />
            <InputGroupAddon align="inline-end">
              <InputGroupText>{t(`admin.fields.market.${name}.suffix`)}</InputGroupText>
            </InputGroupAddon>
          </InputGroup>
        )}
      />
      <span className="text-xs text-muted-foreground">{t(`admin.fields.market.${name}.help`)}</span>
      <FieldError errors={[error]} />
    </Field>
  )
}

function MarketFormFields({ form }: { form: UseFormReturn<MarketFormValues> }) {
  const { t } = useTranslation()
  const { availableLocales } = useStore()
  const { errors } = form.formState
  const defaultLocaleField = form.watch('default_locale')
  const businessEntities = useBusinessEntities().data?.data ?? []
  const defaultEntity = businessEntities.find((entity) => entity.default)
  const defaultEntityLabel = defaultEntity
    ? t('admin.fields.market.business_entity_id.use_default_named', { name: defaultEntity.name })
    : t('admin.fields.market.business_entity_id.use_default')

  return (
    <FieldGroup>
      {errors.root?.message && (
        <p className="text-base text-destructive" role="alert">
          {errors.root.message}
        </p>
      )}

      <Field>
        <FieldLabel htmlFor="market-name">{t('admin.fields.name.label')}</FieldLabel>
        <Input
          id="market-name"
          autoFocus
          placeholder={t('admin.fields.market.name.placeholder')}
          aria-invalid={!!errors.name || undefined}
          {...form.register('name')}
        />
        <FieldError errors={[errors.name]} />
      </Field>

      <Field>
        <FieldLabel htmlFor="market-currency">{t('admin.fields.market.currency.label')}</FieldLabel>
        <Controller
          name="currency"
          control={form.control}
          render={({ field }) => (
            <CurrencySelect
              id="market-currency"
              required
              invalid={!!errors.currency}
              value={field.value}
              onBlur={field.onBlur}
              onChange={field.onChange}
              options={ALL_CURRENCY_CODES}
            />
          )}
        />
        <span className="text-xs text-muted-foreground">
          {t('admin.fields.market.currency.help')}
        </span>
        <FieldError errors={[errors.currency]} />
      </Field>

      <Field>
        <FieldLabel htmlFor="market-default-locale">
          {t('admin.fields.market.default_locale.label')}
        </FieldLabel>
        <Controller
          name="default_locale"
          control={form.control}
          render={({ field }) => (
            <LocaleSelect
              id="market-default-locale"
              required
              invalid={!!errors.default_locale}
              value={field.value}
              onBlur={field.onBlur}
              onChange={field.onChange}
              options={availableLocales}
            />
          )}
        />
        <span className="text-xs text-muted-foreground">
          {t('admin.fields.market.default_locale.help')}
        </span>
        <FieldError errors={[errors.default_locale]} />
      </Field>

      <Field>
        <FieldLabel htmlFor="market-supported-locales">
          {t('admin.fields.market.supported_locales.label')}
        </FieldLabel>
        <Controller
          name="supported_locales"
          control={form.control}
          render={({ field }) => (
            <LocaleSelect
              multiple
              id="market-supported-locales"
              value={field.value}
              onChange={field.onChange}
              options={availableLocales}
              excludeCode={defaultLocaleField}
            />
          )}
        />
        <span className="text-xs text-muted-foreground">
          {t('admin.fields.market.supported_locales.help')}
        </span>
        <FieldError errors={[errors.supported_locales]} />
      </Field>

      <Field>
        <FieldLabel htmlFor="market-countries">
          {t('admin.fields.market.country_codes.label')}
        </FieldLabel>
        <Controller
          name="country_codes"
          control={form.control}
          render={({ field }) => (
            <CountryMultiCombobox value={field.value} onValueChange={field.onChange} />
          )}
        />
        <span className="text-xs text-muted-foreground">
          {t('admin.fields.market.country_codes.help')}
        </span>
        <FieldError errors={[errors.country_codes]} />
      </Field>

      <TaxProviderField form={form} />

      <Field>
        <FieldLabel htmlFor="market-business-entity">
          {t('admin.fields.market.business_entity_id.label')}
        </FieldLabel>
        <Controller
          name="business_entity_id"
          control={form.control}
          render={({ field }) => (
            <Select
              value={field.value || 'default'}
              onValueChange={(value) => field.onChange(value === 'default' ? '' : value)}
            >
              <SelectTrigger id="market-business-entity">
                <SelectValue>
                  {(value) =>
                    !value || value === 'default'
                      ? defaultEntityLabel
                      : (businessEntities.find((entity) => entity.id === value)?.name ??
                        (value as string))
                  }
                </SelectValue>
              </SelectTrigger>
              <SelectContent>
                <SelectItem value="default">{defaultEntityLabel}</SelectItem>
                {businessEntities.map((entity) => (
                  <SelectItem key={entity.id} value={entity.id}>
                    {entity.name}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          )}
        />
        <span className="text-xs text-muted-foreground">
          {t('admin.fields.market.business_entity_id.help')}
        </span>
        <FieldError errors={[errors.business_entity_id]} />
      </Field>

      <MarketDaysField form={form} name="return_window_days" />
      <MarketDaysField form={form} name="withdrawal_period_days" />

      <Field>
        <div className="flex items-start justify-between gap-4">
          <div className="flex flex-col">
            <FieldLabel htmlFor="market-tax-inclusive" className="cursor-pointer">
              {t('admin.fields.market.tax_inclusive.label')}
            </FieldLabel>
            <span className="text-xs text-muted-foreground">
              {t('admin.fields.market.tax_inclusive.help')}
            </span>
          </div>
          <Controller
            name="tax_inclusive"
            control={form.control}
            render={({ field }) => (
              <Switch
                id="market-tax-inclusive"
                checked={!!field.value}
                onCheckedChange={field.onChange}
              />
            )}
          />
        </div>
      </Field>

      <Field>
        <div className="flex items-start justify-between gap-4">
          <div className="flex flex-col">
            <FieldLabel htmlFor="market-default" className="cursor-pointer">
              {t('admin.fields.market.default.label')}
            </FieldLabel>
            <span className="text-xs text-muted-foreground">
              {t('admin.fields.market.default.help')}
            </span>
          </div>
          <Controller
            name="default"
            control={form.control}
            render={({ field }) => (
              <Switch
                id="market-default"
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
