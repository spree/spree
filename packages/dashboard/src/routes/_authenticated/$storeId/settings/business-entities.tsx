import { zodResolver } from '@hookform/resolvers/zod'
import type { BusinessEntity } from '@spree/admin-sdk'
import { CONSUMER_DOCUMENTS } from '@spree/core'
import {
  AddressFormDialog,
  adminClient,
  Can,
  mapSpreeErrorsToForm,
  ResourceTable,
  resourceSearchSchema,
  Subject,
  useDisplayName,
  usePermissions,
} from '@spree/dashboard-core'
import {
  AddressBlock,
  Button,
  Field,
  FieldDescription,
  FieldError,
  FieldGroup,
  FieldLabel,
  Input,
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
  TaxIdentifierKindCombobox,
  Textarea,
  useConfirm,
  useRowClickBridge,
} from '@spree/dashboard-ui'
import { PencilIcon, PlusIcon, Trash2Icon } from '@spree/dashboard-ui/icons'
import { createFileRoute, useNavigate } from '@tanstack/react-router'
import { useEffect, useMemo, useState } from 'react'
import { Controller, type UseFormReturn, useFieldArray, useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { z } from 'zod/v4'
import {
  useBusinessEntities,
  useBusinessEntity,
  useCreateBusinessEntity,
  useDeleteBusinessEntity,
  useUpdateBusinessEntity,
} from '../../../../hooks/use-business-entities'
import { useTaxProviders } from '../../../../hooks/use-tax-rates'
import {
  AVALARA_SYSTEM,
  BUSINESS_ENTITY_DEFAULTS,
  type BusinessEntityFormValues,
  businessEntityFormSchema,
  businessEntityValuesToParams,
  taxNumberKey,
} from '../../../../schemas/business-entity'
import { TAX_IDENTIFIER_DEFAULTS } from '../../../../schemas/company'
import '../../../../tables/business-entities'

const businessEntitiesSearchSchema = resourceSearchSchema.extend({
  edit: z.string().optional(),
  new: z.coerce.boolean().optional(),
})

export const Route = createFileRoute('/_authenticated/$storeId/settings/business-entities')({
  validateSearch: businessEntitiesSearchSchema,
  component: BusinessEntitiesPage,
})

function BusinessEntitiesPage() {
  const { t } = useTranslation()
  const search = Route.useSearch() as z.infer<typeof businessEntitiesSearchSchema>
  const navigate = useNavigate()
  const confirm = useConfirm()
  const deleteMutation = useDeleteBusinessEntity()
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

  useRowClickBridge('data-business-entity-id', openEdit)

  async function handleDelete(entity: BusinessEntity) {
    const ok = await confirm({
      title: t('admin.business_entities.delete_confirm.title'),
      message: t('admin.business_entities.delete_confirm.message', { name: entity.name }),
      variant: 'destructive',
      confirmLabel: t('admin.actions.delete'),
    })
    if (!ok) return
    await deleteMutation.mutateAsync(entity.id).catch(() => undefined)
  }

  return (
    <>
      <ResourceTable<BusinessEntity>
        tableKey="business-entities"
        queryKey="business-entities"
        queryFn={(params) => adminClient.businessEntities.list(params)}
        searchParams={search}
        rowActions={(entity) => (
          <RowActions
            actions={[
              { key: 'edit', onSelect: () => openEdit(entity.id) },
              {
                key: 'delete',
                destructive: true,
                // The default entity is never deleted: another takes over first.
                visible: !entity.default && permissions.can('destroy', Subject.BusinessEntity),
                disabled: deleteMutation.isPending,
                onSelect: () => handleDelete(entity),
              },
            ]}
          />
        )}
        actions={
          <Can I="create" a={Subject.BusinessEntity}>
            <Button size="sm" className="h-[2.125rem]" onClick={openCreate}>
              <PlusIcon className="size-4" />
              {t('admin.business_entities.add_cta')}
            </Button>
          </Can>
        }
      />

      {isCreating && <CreateBusinessEntitySheet onOpenChange={(o) => !o && closeSheet()} />}
      {editId && (
        <EditBusinessEntitySheet
          key={editId}
          id={editId}
          onOpenChange={(o) => !o && closeSheet()}
        />
      )}
    </>
  )
}

function CreateBusinessEntitySheet({ onOpenChange }: { onOpenChange: (open: boolean) => void }) {
  const { t } = useTranslation()
  const createMutation = useCreateBusinessEntity()
  const form = useForm<BusinessEntityFormValues>({
    resolver: zodResolver(businessEntityFormSchema),
    defaultValues: BUSINESS_ENTITY_DEFAULTS,
  })
  const avalaraCodeIsFree = useAvalaraCodeCheck(form)

  async function onSubmit(values: BusinessEntityFormValues) {
    if (!(await avalaraCodeIsFree(values))) return

    try {
      await createMutation.mutateAsync({
        ...businessEntityValuesToParams(values),
        ...(values.address ? { address: values.address } : {}),
        ...(values.external_references[AVALARA_SYSTEM]
          ? { external_references: values.external_references }
          : {}),
      })
      onOpenChange(false)
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  return (
    <Sheet open onOpenChange={onOpenChange}>
      <SheetContent>
        <SheetHeader>
          <SheetTitle>{t('admin.business_entities.add_cta')}</SheetTitle>
          <SheetDescription>{t('admin.business_entities.create_description')}</SheetDescription>
        </SheetHeader>
        <form onSubmit={form.handleSubmit(onSubmit)} className="flex min-h-0 flex-1 flex-col">
          <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-4">
            <BusinessEntityFormFields form={form} />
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
                : t('admin.business_entities.create_label')}
            </Button>
          </SheetFooter>
        </form>
      </SheetContent>
    </Sheet>
  )
}

function EditBusinessEntitySheet({
  id,
  onOpenChange,
}: {
  id: string
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const { data: entity, isLoading } = useBusinessEntity(id)
  const updateMutation = useUpdateBusinessEntity(id)
  const form = useForm<BusinessEntityFormValues>({
    resolver: zodResolver(businessEntityFormSchema),
    defaultValues: BUSINESS_ENTITY_DEFAULTS,
  })
  const avalaraCodeIsFree = useAvalaraCodeCheck(form, id)

  useEffect(() => {
    if (!entity) return

    const { address } = entity
    form.reset({
      name: entity.name,
      registration_number: entity.registration_number ?? '',
      default: entity.default,
      invoice_number_format: entity.invoice_number_format,
      receipt_number_format: entity.receipt_number_format,
      credit_note_number_format: entity.credit_note_number_format,
      consumer_document: entity.consumer_document,
      invoice_title: entity.invoice_title ?? '',
      invoice_footer: entity.invoice_footer ?? '',
      address: address
        ? {
            address1: address.address1 ?? '',
            address2: address.address2 ?? '',
            city: address.city ?? '',
            postal_code: address.postal_code ?? '',
            country_code: address.country_code,
            state_code: address.state_code ?? '',
            phone: address.phone ?? '',
          }
        : null,
      external_references: {
        [AVALARA_SYSTEM]: entity.external_references[AVALARA_SYSTEM] ?? '',
      },
      tax_identifiers: entity.tax_identifiers.map(({ kind, value }) => ({ kind, value })),
    })
  }, [entity, form])

  // The country each saved number was issued in, which the server reads from
  // the number.
  const taxNumberCountries = useMemo(
    () =>
      Object.fromEntries(
        (entity?.tax_identifiers ?? []).flatMap(({ kind, value, country_code }) =>
          country_code ? [[taxNumberKey(kind, value), country_code]] : [],
        ),
      ),
    [entity],
  )

  async function onSubmit(values: BusinessEntityFormValues) {
    if (!(await avalaraCodeIsFree(values))) return

    try {
      await updateMutation.mutateAsync({
        ...businessEntityValuesToParams(values),
        // An address nobody touched is not rewritten.
        ...(values.address && form.formState.dirtyFields.address
          ? { address: values.address }
          : {}),
        // Nor is a company code: a blank one sent on purpose removes it.
        ...(form.formState.dirtyFields.external_references
          ? { external_references: values.external_references }
          : {}),
      })
      onOpenChange(false)
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  return (
    <Sheet open onOpenChange={onOpenChange}>
      <SheetContent>
        <SheetHeader>
          <SheetTitle>{entity?.name ?? t('admin.business_entities.edit_sheet_title')}</SheetTitle>
          <SheetDescription>{t('admin.business_entities.edit_description')}</SheetDescription>
        </SheetHeader>
        {isLoading || !entity ? (
          <div className="p-4 text-base text-muted-foreground">{t('admin.common.loading')}</div>
        ) : (
          <form onSubmit={form.handleSubmit(onSubmit)} className="flex min-h-0 flex-1 flex-col">
            <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-4">
              <BusinessEntityFormFields
                form={form}
                isDefault={entity.default}
                hasAvalaraCode={!!entity.external_references[AVALARA_SYSTEM]}
                taxNumberCountries={taxNumberCountries}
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

/**
 * Refuses an Avalara company code another business entity already holds,
 * naming that entity. A company code names one company, and the server
 * refuses it too, without saying who has it.
 */
function useAvalaraCodeCheck(form: UseFormReturn<BusinessEntityFormValues>, currentId?: string) {
  const { t } = useTranslation()
  const { data: entities, refetch } = useBusinessEntities()

  const holderOf = (code: string, list: typeof entities) =>
    list?.data.find(
      (entity) => entity.id !== currentId && entity.external_references[AVALARA_SYSTEM] === code,
    )

  return async (values: BusinessEntityFormValues) => {
    const code = values.external_references[AVALARA_SYSTEM]
    if (!code || !holderOf(code, entities)) return true

    // The cached list may predate another session freeing the code.
    const holder = holderOf(code, (await refetch()).data)
    if (!holder) return true

    form.setError(
      `external_references.${AVALARA_SYSTEM}`,
      {
        type: 'validate',
        message: t('admin.business_entities.errors.avalara_company_code_taken', {
          name: holder.name,
        }),
      },
      { shouldFocus: true },
    )
    return false
  }
}

const NUMBER_FORMAT_FIELDS = [
  'invoice_number_format',
  'receipt_number_format',
  'credit_note_number_format',
] as const

function BusinessEntityFormFields({
  form,
  isDefault = false,
  hasAvalaraCode = false,
  taxNumberCountries = {},
}: {
  form: UseFormReturn<BusinessEntityFormValues>
  /** The saved entity is the store's default, which only another entity can take over. */
  isDefault?: boolean
  /** The saved entity has an Avalara company code, shown even after Avalara is disconnected. */
  hasAvalaraCode?: boolean
  /** Country codes of the saved tax numbers, by `taxNumberKey`. */
  taxNumberCountries?: Record<string, string>
}) {
  const { t } = useTranslation()
  const { errors } = form.formState
  const [editingAddress, setEditingAddress] = useState(false)
  const address = form.watch('address')
  const taxIdentifiers = useFieldArray({ control: form.control, name: 'tax_identifiers' })
  // Fresh, because Avalara may have been connected on the integrations page since the list was read.
  const { data: taxProviders } = useTaxProviders({ fresh: true })
  // Asked for only by a store that calculates tax through Avalara.
  const showAvalaraCode =
    hasAvalaraCode ||
    !!taxProviders?.data.some((provider) => provider.id === AVALARA_SYSTEM && provider.available)
  const avalaraCodeError = errors.external_references?.[AVALARA_SYSTEM]
  const taxNumbers = form.watch('tax_identifiers')
  const regionName = useDisplayName('region')

  return (
    <FieldGroup>
      {errors.root?.message && (
        <p className="text-base text-destructive" role="alert">
          {errors.root.message}
        </p>
      )}

      <Field>
        <FieldLabel htmlFor="business-entity-name">
          {t('admin.fields.business_entity.name.label')}
        </FieldLabel>
        <Input
          id="business-entity-name"
          autoFocus
          aria-invalid={!!errors.name || undefined}
          {...form.register('name')}
        />
        <FieldDescription>{t('admin.fields.business_entity.name.help')}</FieldDescription>
        <FieldError errors={[errors.name]} />
      </Field>

      <Field>
        <FieldLabel htmlFor="business-entity-registration-number" optional>
          {t('admin.fields.business_entity.registration_number.label')}
        </FieldLabel>
        <Input
          id="business-entity-registration-number"
          aria-invalid={!!errors.registration_number || undefined}
          {...form.register('registration_number')}
        />
        <FieldError errors={[errors.registration_number]} />
      </Field>

      <section aria-labelledby="business-entity-address" className="flex flex-col gap-1.5">
        <div className="flex min-h-7 items-center justify-between gap-2">
          <h3 id="business-entity-address" className="font-medium text-base">
            {t('admin.fields.business_entity.address.label')}
          </h3>
          <Button
            type="button"
            variant="ghost"
            size="icon-sm"
            onClick={() => setEditingAddress(true)}
            aria-label={t('admin.business_entities.edit_address')}
          >
            <PencilIcon className="size-4" />
          </Button>
        </div>
        <AddressBlock
          address={address ? { ...address, state_text: address.state_code } : null}
          emptyText={t('admin.business_entities.no_address')}
        />
        <FieldError errors={[errors.address]} />
      </section>

      <section aria-labelledby="business-entity-tax-numbers" className="flex flex-col gap-2">
        <div>
          <h3 id="business-entity-tax-numbers" className="font-medium text-base">
            {t('admin.fields.business_entity.tax_identifiers.label')}
          </h3>
          <p className="text-muted-foreground text-base">
            {t('admin.fields.business_entity.tax_identifiers.help')}
          </p>
        </div>
        {taxIdentifiers.fields.map((row, index) => {
          const rowErrors = errors.tax_identifiers?.[index]
          const { kind = '', value = '' } = taxNumbers[index] ?? {}
          const country = taxNumberCountries[taxNumberKey(kind, value)]
          return (
            <div key={row.id} className="flex flex-col gap-1">
              <div className="flex items-start gap-2">
                <div className="min-w-0 flex-1">
                  <Controller
                    name={`tax_identifiers.${index}.kind`}
                    control={form.control}
                    render={({ field }) => (
                      <TaxIdentifierKindCombobox
                        id={`business-entity-tax-kind-${index}`}
                        value={field.value}
                        onValueChange={field.onChange}
                        invalid={!!rowErrors?.kind}
                        aria-label={t('admin.fields.tax_identifier.kind.label')}
                      />
                    )}
                  />
                </div>
                <Input
                  className="min-w-0 flex-1"
                  aria-label={t('admin.fields.tax_identifier.value.label')}
                  placeholder={t('admin.fields.tax_identifier.value.placeholder')}
                  aria-invalid={!!rowErrors?.value || undefined}
                  {...form.register(`tax_identifiers.${index}.value`)}
                />
                <Button
                  type="button"
                  variant="ghost"
                  size="icon"
                  onClick={() => taxIdentifiers.remove(index)}
                  aria-label={t('admin.business_entities.remove_tax_number')}
                >
                  <Trash2Icon className="size-4" />
                </Button>
              </div>
              {country && (
                <p className="text-muted-foreground text-xs">
                  {t('admin.business_entities.tax_number_country', {
                    country: regionName(country) ?? country,
                  })}
                </p>
              )}
              <FieldError errors={[rowErrors?.kind, rowErrors?.value]} />
            </div>
          )
        })}
        <Button
          type="button"
          variant="outline"
          size="sm"
          className="self-start"
          onClick={() => taxIdentifiers.append(TAX_IDENTIFIER_DEFAULTS)}
        >
          <PlusIcon className="size-4" />
          {t('admin.business_entities.add_tax_number')}
        </Button>
      </section>

      {showAvalaraCode && (
        <Field>
          <FieldLabel htmlFor="business-entity-avalara-company-code" optional>
            {t('admin.fields.business_entity.avalara_company_code.label')}
          </FieldLabel>
          <Input
            id="business-entity-avalara-company-code"
            className="font-mono"
            autoComplete="off"
            aria-invalid={!!avalaraCodeError || undefined}
            {...form.register(`external_references.${AVALARA_SYSTEM}`)}
          />
          <FieldDescription>
            {t('admin.fields.business_entity.avalara_company_code.help')}
          </FieldDescription>
          <FieldError errors={[avalaraCodeError]} />
        </Field>
      )}

      <Field>
        <FieldLabel htmlFor="business-entity-consumer-document">
          {t('admin.fields.business_entity.consumer_document.label')}
        </FieldLabel>
        <Controller
          name="consumer_document"
          control={form.control}
          render={({ field }) => (
            <Select value={field.value} onValueChange={field.onChange}>
              <SelectTrigger id="business-entity-consumer-document">
                <SelectValue>
                  {(value) => t(`admin.fields.business_entity.consumer_document.options.${value}`)}
                </SelectValue>
              </SelectTrigger>
              <SelectContent>
                {CONSUMER_DOCUMENTS.map((document) => (
                  <SelectItem key={document} value={document}>
                    {t(`admin.fields.business_entity.consumer_document.options.${document}`)}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          )}
        />
        <FieldDescription>
          {t('admin.fields.business_entity.consumer_document.help')}
        </FieldDescription>
        <FieldError errors={[errors.consumer_document]} />
      </Field>

      <Field>
        <FieldLabel htmlFor="business-entity-invoice-title" optional>
          {t('admin.fields.business_entity.invoice_title.label')}
        </FieldLabel>
        <Input
          id="business-entity-invoice-title"
          placeholder={t('admin.fields.business_entity.invoice_title.placeholder')}
          aria-invalid={!!errors.invoice_title || undefined}
          {...form.register('invoice_title')}
        />
        <FieldDescription>{t('admin.fields.business_entity.invoice_title.help')}</FieldDescription>
        <FieldError errors={[errors.invoice_title]} />
      </Field>

      <Field>
        <FieldLabel htmlFor="business-entity-invoice-footer" optional>
          {t('admin.fields.business_entity.invoice_footer.label')}
        </FieldLabel>
        <Textarea
          id="business-entity-invoice-footer"
          rows={3}
          aria-invalid={!!errors.invoice_footer || undefined}
          {...form.register('invoice_footer')}
        />
        <FieldDescription>{t('admin.fields.business_entity.invoice_footer.help')}</FieldDescription>
        <FieldError errors={[errors.invoice_footer]} />
      </Field>

      <section aria-labelledby="business-entity-number-formats" className="flex flex-col gap-3">
        <div>
          <h3 id="business-entity-number-formats" className="font-medium text-base">
            {t('admin.business_entities.number_formats.title')}
          </h3>
          <p className="text-muted-foreground text-base">
            {t('admin.business_entities.number_formats.help')}
          </p>
        </div>
        {NUMBER_FORMAT_FIELDS.map((name) => (
          <Field key={name}>
            <FieldLabel htmlFor={`business-entity-${name}`}>
              {t(`admin.fields.business_entity.${name}.label`)}
            </FieldLabel>
            <Input
              id={`business-entity-${name}`}
              className="font-mono"
              aria-invalid={!!errors[name] || undefined}
              {...form.register(name)}
            />
            <FieldError errors={[errors[name]]} />
          </Field>
        ))}
      </section>

      <Field>
        <div className="flex items-start justify-between gap-4">
          <div className="flex flex-col">
            <FieldLabel htmlFor="business-entity-default" className="cursor-pointer">
              {t('admin.fields.business_entity.default.label')}
            </FieldLabel>
            <span className="text-xs text-muted-foreground">
              {t(
                isDefault
                  ? 'admin.fields.business_entity.default.help_locked'
                  : 'admin.fields.business_entity.default.help',
              )}
            </span>
          </div>
          <Controller
            name="default"
            control={form.control}
            render={({ field }) => (
              <Switch
                id="business-entity-default"
                checked={!!field.value}
                onCheckedChange={field.onChange}
                disabled={isDefault}
              />
            )}
          />
        </div>
        <FieldError errors={[errors.default]} />
      </Field>

      {editingAddress && (
        <AddressFormDialog
          title={t('admin.fields.business_entity.address.label')}
          description={t('admin.business_entities.address_description')}
          address={address}
          open
          // Addressed to the company, whose legal name is the field above.
          business
          companyHidden
          onOpenChange={setEditingAddress}
          onSave={({ address1, address2, city, postal_code, country_code, state_code, phone }) => {
            form.setValue(
              'address',
              { address1, address2, city, postal_code, country_code, state_code, phone },
              { shouldDirty: true },
            )
            setEditingAddress(false)
          }}
        />
      )}
    </FieldGroup>
  )
}
