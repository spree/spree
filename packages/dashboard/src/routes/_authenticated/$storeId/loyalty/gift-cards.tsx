import { zodResolver } from '@hookform/resolvers/zod'
import type { GiftCard } from '@spree/admin-sdk'
import {
  Can,
  CurrencySelect,
  currencyParts,
  ImportButton,
  isCurrencyCode,
  mapSpreeErrorsToForm,
  ResourceTable,
  resourceSearchSchema,
  StoreDatePicker,
  Subject,
  useMoneyLocale,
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
  Item,
  RowActions,
  Sheet,
  SheetContent,
  SheetDescription,
  SheetFooter,
  SheetHeader,
  SheetTitle,
  useConfirm,
  useRowClickBridge,
} from '@spree/dashboard-ui'
import { PlusIcon } from '@spree/dashboard-ui/icons'
import { createFileRoute, useNavigate } from '@tanstack/react-router'
import { useEffect, useRef } from 'react'
import { Controller, type UseFormReturn, useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { z } from 'zod/v4'
import { CustomerCombobox } from '../../../../components/spree/customers/customer-combobox'
import { ImportWizardDialog } from '../../../../components/spree/imports/import-wizard-dialog'
import {
  importWizardSearchSchema,
  useImportWizardSearch,
} from '../../../../components/spree/imports/import-wizard-search'
import {
  listGiftCards,
  useCreateGiftCard,
  useCreateGiftCardBatch,
  useDeleteGiftCard,
  useGiftCard,
  useUpdateGiftCard,
} from '../../../../hooks/use-gift-cards'
import {
  BATCH_LIMIT,
  type GiftCardCreateFormValues,
  type GiftCardEditFormValues,
  giftCardBatchValuesToParams,
  giftCardCreateFormSchema,
  giftCardEditFormSchema,
  giftCardEditValuesToParams,
  giftCardSingleValuesToParams,
} from '../../../../schemas/gift-card'
import '../../../../tables/gift-cards'
import { Money } from '@spree/dashboard-core'
import {
  DraftCustomFieldsCard,
  useCustomFieldsDraft,
} from '../../../../components/spree/custom-fields/custom-fields-inline'

const giftCardsSearchSchema = resourceSearchSchema.extend({
  ...importWizardSearchSchema.shape,
  edit: z.string().optional(),
  new: z.coerce.boolean().optional(),
})

export const Route = createFileRoute('/_authenticated/$storeId/loyalty/gift-cards')({
  validateSearch: giftCardsSearchSchema,
  component: GiftCardsPage,
})

// `customer` chips on every row need the customer association inlined;
// `created_by` is shown in the edit sheet; `gift_card_batch` powers the
// per-row batch chip + filter. Pulling them on the index keeps the table
// self-sufficient without a follow-up fetch per row.
const LIST_EXPAND = ['customer', 'created_by', 'gift_card_batch']

function GiftCardsPage() {
  const { t } = useTranslation()
  const search = Route.useSearch() as z.infer<typeof giftCardsSearchSchema>
  const navigate = useNavigate()
  const confirm = useConfirm()
  const deleteMutation = useDeleteGiftCard()
  const { permissions } = usePermissions()

  const wizard = useImportWizardSearch(search)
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

  useRowClickBridge('data-gift-card-id', openEdit)

  async function handleDelete(giftCard: GiftCard) {
    const ok = await confirm({
      title: t('admin.pages.promotions.gift_cards.delete_confirm.title'),
      message: t('admin.pages.promotions.gift_cards.delete_confirm.message', {
        code: giftCard.code,
      }),
      variant: 'destructive',
      confirmLabel: t('admin.actions.delete'),
    })
    if (!ok) return
    await deleteMutation.mutateAsync(giftCard.id).catch(() => undefined)
  }

  return (
    <>
      <ResourceTable<GiftCard>
        tableKey="gift-cards"
        queryKey="gift-cards"
        queryFn={listGiftCards}
        searchParams={search}
        defaultParams={{ expand: LIST_EXPAND }}
        rowActions={(giftCard) => (
          <RowActions
            actions={[
              { key: 'edit', onSelect: () => openEdit(giftCard.id) },
              {
                key: 'delete',
                destructive: true,
                visible: permissions.can('destroy', Subject.GiftCard),
                disabled: deleteMutation.isPending,
                onSelect: () => handleDelete(giftCard),
              },
            ]}
          />
        )}
        actions={
          <>
            <ImportButton
              type="gift_cards"
              subject={Subject.GiftCard}
              onCreated={(imp) => wizard.open(imp.id)}
            />
            <Can I="create" a={Subject.GiftCard}>
              <Button size="sm" className="h-[2.125rem]" onClick={openCreate}>
                <PlusIcon className="size-4" />
                {t('admin.pages.promotions.gift_cards.new_cta')}
              </Button>
            </Can>
          </>
        }
      />
      <ImportWizardDialog importId={wizard.importId} onClose={wizard.close} />

      {isCreating && <CreateGiftCardSheet open onOpenChange={(o) => !o && closeSheet()} />}
      {editId && <EditGiftCardSheet id={editId} open onOpenChange={(o) => !o && closeSheet()} />}
    </>
  )
}

// ----------------------------------------------------------------------------
// Create sheet — single sheet for both single-issue and batch-issue. The
// flow branches off `quantity`: `1` posts to `/gift_cards`; `>1` posts to
// `/gift_card_batches` (server generates `codes_count` cards).
// ----------------------------------------------------------------------------

function CreateGiftCardSheet({
  open,
  onOpenChange,
}: {
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const createMutation = useCreateGiftCard()
  const createBatchMutation = useCreateGiftCardBatch()
  // `CurrencySelect` falls back to the store default visually, but we have to
  // seed `currency` here too so react-hook-form's validator doesn't reject
  // the submit on a blank string before `mutate` ever runs.
  const { defaultCurrency } = useStore()
  const form = useForm<GiftCardCreateFormValues>({
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    resolver: zodResolver(giftCardCreateFormSchema) as any,
    defaultValues: {
      code: '',
      // Empty so the input shows its placeholder; the form's `amount` is a
      // STRING, never coerced to a number.
      amount: '',
      currency: defaultCurrency,
      expires_at: '',
      customer_id: '',
      quantity: 1,
    },
  })

  const quantity = form.watch('quantity')
  const isBatch = Number(quantity) > 1

  async function onSubmit(values: GiftCardCreateFormValues) {
    try {
      if (Number(values.quantity) > 1) {
        await createBatchMutation.mutateAsync(giftCardBatchValuesToParams(values))
      } else {
        await createMutation.mutateAsync(giftCardSingleValuesToParams(values))
      }
      form.reset()
      onOpenChange(false)
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  return (
    <Sheet
      open={open}
      onOpenChange={(next) => {
        if (!next) form.reset()
        onOpenChange(next)
      }}
    >
      <SheetContent>
        <SheetHeader>
          <SheetTitle>{t('admin.pages.promotions.gift_cards.new_sheet_title')}</SheetTitle>
          <SheetDescription>
            {t('admin.pages.promotions.gift_cards.sheet.create_description')}
          </SheetDescription>
        </SheetHeader>
        <form onSubmit={form.handleSubmit(onSubmit)} className="flex min-h-0 flex-1 flex-col">
          <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-4">
            {form.formState.errors.root?.message && (
              <p className="text-base text-destructive" role="alert">
                {form.formState.errors.root.message}
              </p>
            )}
            <CreateGiftCardFormFields form={form} isBatch={isBatch} />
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
                : isBatch
                  ? t('admin.pages.promotions.gift_cards.create_batch_cta', { count: quantity })
                  : t('admin.pages.promotions.gift_cards.create_label')}
            </Button>
          </SheetFooter>
        </form>
      </SheetContent>
    </Sheet>
  )
}

// ----------------------------------------------------------------------------
// Edit sheet
// ----------------------------------------------------------------------------

function EditGiftCardSheet({
  id,
  open,
  onOpenChange,
}: {
  id: string
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const { data: giftCard, isLoading } = useGiftCard(id, ['customer', 'created_by', 'orders'])
  const updateMutation = useUpdateGiftCard(id)
  const customFields = useCustomFieldsDraft('gift_card', id)

  const form = useForm<GiftCardEditFormValues>({
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    resolver: zodResolver(giftCardEditFormSchema) as any,
    defaultValues: {
      code: '',
      // `amount` is a STRING — hydrated from the API's canonical decimal.
      amount: '',
      expires_at: '',
      customer_id: '',
    },
  })

  // Reset only when the *record identity* changes (or the form is pristine)
  // so a background refetch can't clobber unsaved edits in the sheet.
  const prevGiftCardIdRef = useRef<string | undefined>(undefined)
  useEffect(() => {
    if (!giftCard) return
    const idChanged = giftCard.id !== prevGiftCardIdRef.current
    if (idChanged || !form.formState.isDirty) {
      prevGiftCardIdRef.current = giftCard.id
      form.reset({
        code: giftCard.code,
        // Keep amount as the canonical decimal string the API returns; the
        // number input hands edits back canonical too.
        amount: giftCard.amount != null ? String(giftCard.amount) : '',
        currency: giftCard.currency,
        expires_at: giftCard.expires_at ?? '',
        customer_id: giftCard.customer?.id ?? '',
      })
    }
  }, [giftCard, form])

  async function onSubmit(values: GiftCardEditFormValues) {
    try {
      // A read-only card can still have its custom fields changed. The card
      // saves first and is marked clean, so a retry after a failed custom field
      // save sends only the custom fields.
      const savesRecord = editable && form.formState.isDirty
      if (savesRecord) {
        await updateMutation.mutateAsync(giftCardEditValuesToParams(values))
        form.reset(values)
      }
      if (!(await customFields.save({ announce: !savesRecord }))) return
      onOpenChange(false)
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  // Server-side `editable?` is `active?` — redeemed/canceled cards are
  // read-only. Don't even show the form for those; let staff see the audit
  // info only.
  const editable = giftCard?.active ?? false

  return (
    <Sheet open={open} onOpenChange={onOpenChange}>
      <SheetContent>
        <SheetHeader>
          <SheetTitle>
            {giftCard?.code ?? t('admin.pages.promotions.gift_cards.edit_sheet_title')}
          </SheetTitle>
          <SheetDescription>
            {t('admin.pages.promotions.gift_cards.sheet.edit_description')}
          </SheetDescription>
        </SheetHeader>
        {isLoading ? (
          <div className="p-4 text-base text-muted-foreground">{t('admin.common.loading')}</div>
        ) : !giftCard ? (
          <div className="p-4 text-base text-muted-foreground">
            {t('admin.pages.promotions.gift_cards.not_found')}
          </div>
        ) : (
          <form onSubmit={form.handleSubmit(onSubmit)} className="flex min-h-0 flex-1 flex-col">
            <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-4">
              {form.formState.errors.root?.message && (
                <p className="text-base text-destructive" role="alert">
                  {form.formState.errors.root.message}
                </p>
              )}
              <EditGiftCardFormFields form={form} readOnly={!editable} />
              <GiftCardUsageSummary giftCard={giftCard} />
              <DraftCustomFieldsCard draft={customFields} hideWhenEmpty />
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
                  form.formState.isSubmitting ||
                  !((editable && form.formState.isDirty) || customFields.isDirty)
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

// ----------------------------------------------------------------------------
// Form fields
// ----------------------------------------------------------------------------

function CustomerPickerController({
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  form,
  readOnly = false,
}: {
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  form: any
  readOnly?: boolean
}) {
  const { t } = useTranslation()
  return (
    <Controller
      name="customer_id"
      control={form.control}
      render={({ field }) =>
        readOnly ? (
          <div className="text-base text-muted-foreground">
            {field.value || t('admin.pages.promotions.gift_cards.no_customer')}
          </div>
        ) : (
          <CustomerCombobox
            queryKey="gift-card-customer-picker"
            value={field.value}
            onChange={(id) => field.onChange(id ?? '')}
          />
        )
      }
    />
  )
}

function AmountCurrencyRow<T extends GiftCardCreateFormValues | GiftCardEditFormValues>({
  form,
  readOnly,
  currencyLocked,
}: {
  form: UseFormReturn<T>
  readOnly: boolean
  /** True on edit — currency can't change after creation. */
  currencyLocked: boolean
}) {
  const { t } = useTranslation()
  const errors = form.formState.errors as Record<string, { message?: string } | undefined>
  const moneyLocale = useMoneyLocale()
  const watchedCurrency: unknown = form.watch('currency' as never)
  const { symbol: currencySymbol } = currencyParts(
    isCurrencyCode(watchedCurrency) ? watchedCurrency : 'USD',
    moneyLocale,
  )
  return (
    <div className="grid grid-cols-2 gap-3">
      <Field>
        <FieldLabel htmlFor="amount">{t('admin.fields.gift_card.amount.label')}</FieldLabel>
        <InputGroup>
          <InputGroupAddon>
            <InputGroupText>{currencySymbol}</InputGroupText>
          </InputGroupAddon>
          <InputGroupInput
            id="amount"
            type="number"
            step="any"
            min={0}
            disabled={readOnly}
            aria-invalid={!!errors.amount || undefined}
            {...form.register('amount' as never)}
          />
        </InputGroup>
        <FieldError errors={[errors.amount]} />
      </Field>

      <Field>
        <FieldLabel htmlFor="currency">{t('admin.fields.gift_card.currency.label')}</FieldLabel>
        <Controller
          name={'currency' as never}
          control={form.control}
          render={({ field }) => (
            <CurrencySelect
              id="currency"
              value={isCurrencyCode(field.value) ? field.value : undefined}
              onChange={field.onChange}
              disabled={readOnly || currencyLocked}
            />
          )}
        />
      </Field>
    </div>
  )
}

function CreateGiftCardFormFields({
  form,
  isBatch,
}: {
  form: UseFormReturn<GiftCardCreateFormValues>
  isBatch: boolean
}) {
  const { t } = useTranslation()
  const { errors } = form.formState
  return (
    <FieldGroup>
      <Field>
        <FieldLabel htmlFor="quantity">{t('admin.fields.gift_card.quantity.label')}</FieldLabel>
        <Input
          id="quantity"
          type="number"
          min={1}
          max={BATCH_LIMIT}
          step={1}
          aria-invalid={!!errors.quantity || undefined}
          {...form.register('quantity')}
        />
        <p className="text-xs text-muted-foreground">{t('admin.fields.gift_card.quantity.help')}</p>
        <FieldError errors={[errors.quantity]} />
      </Field>

      <Field>
        <FieldLabel htmlFor="code">
          {isBatch
            ? t('admin.pages.promotions.gift_cards.prefix.label')
            : t('admin.fields.gift_card.code.label')}
        </FieldLabel>
        <Input
          id="code"
          placeholder={t(
            isBatch
              ? 'admin.pages.promotions.gift_cards.prefix.placeholder'
              : 'admin.pages.promotions.gift_cards.prefix.auto_placeholder',
          )}
          aria-invalid={!!errors.code || undefined}
          {...form.register('code')}
        />
        {!isBatch && (
          <p className="text-xs text-muted-foreground">{t('admin.fields.gift_card.code.help')}</p>
        )}
        <FieldError errors={[errors.code]} />
      </Field>

      <AmountCurrencyRow form={form} readOnly={false} currencyLocked={false} />

      <Field>
        <FieldLabel htmlFor="expires_at">{t('admin.fields.gift_card.expires_at.label')}</FieldLabel>
        <Controller
          name="expires_at"
          control={form.control}
          render={({ field }) => (
            <StoreDatePicker
              value={field.value || null}
              onChange={(next) => field.onChange(next ?? '')}
              placeholder={t('admin.fields.gift_card.expires_at.placeholder')}
              inline
            />
          )}
        />
        <FieldError errors={[form.formState.errors.expires_at]} />
      </Field>

      {/* A single customer can't be attached to a whole batch — hide the
          field in batch mode to make the difference obvious. */}
      {!isBatch && (
        <Field>
          <FieldLabel>{`${t('admin.fields.gift_card.customer_id.label')} (${t('admin.common.optional').toLowerCase()})`}</FieldLabel>
          <CustomerPickerController form={form} />
          <FieldError errors={[errors.customer_id]} />
        </Field>
      )}
    </FieldGroup>
  )
}

function EditGiftCardFormFields({
  form,
  readOnly = false,
}: {
  form: UseFormReturn<GiftCardEditFormValues>
  readOnly?: boolean
}) {
  const { t } = useTranslation()
  return (
    <FieldGroup>
      <AmountCurrencyRow form={form} readOnly={readOnly} currencyLocked />

      <Field>
        <FieldLabel htmlFor="expires_at">{t('admin.fields.gift_card.expires_at.label')}</FieldLabel>
        <Controller
          name="expires_at"
          control={form.control}
          render={({ field }) => (
            <StoreDatePicker
              value={field.value || null}
              onChange={(next) => field.onChange(next ?? '')}
              placeholder={t('admin.fields.gift_card.expires_at.placeholder')}
              disabled={readOnly}
              inline
            />
          )}
        />
        <FieldError errors={[form.formState.errors.expires_at]} />
      </Field>

      <Field>
        <FieldLabel>{`${t('admin.fields.gift_card.customer_id.label')} (${t('admin.common.optional').toLowerCase()})`}</FieldLabel>
        <CustomerPickerController form={form} readOnly={readOnly} />
        <FieldError
          errors={[
            (form.formState.errors as Record<string, { message?: string } | undefined>).customer_id,
          ]}
        />
      </Field>
    </FieldGroup>
  )
}

// ----------------------------------------------------------------------------
// Usage summary — shown inside the edit sheet so staff can see redemption
// progress without leaving the modal.
// ----------------------------------------------------------------------------

function GiftCardUsageSummary({ giftCard }: { giftCard: GiftCard }) {
  const { t } = useTranslation()
  return (
    <Item variant="muted" className="flex-col items-stretch gap-2">
      <div className="font-medium">{t('admin.pages.promotions.gift_cards.usage.title')}</div>
      <div className="grid grid-cols-2 gap-1 text-muted-foreground">
        <span>{t('admin.fields.amount.label')}</span>
        <span className="text-right text-foreground tabular-nums">
          <Money amount={giftCard.amount} currency={giftCard.currency} />
        </span>
        <span>{t('admin.pages.promotions.gift_cards.usage.used')}</span>
        <span className="text-right text-foreground tabular-nums">
          <Money amount={giftCard.amount_used} currency={giftCard.currency} />
        </span>
        <span>{t('admin.pages.promotions.gift_cards.usage.remaining')}</span>
        <span className="text-right text-foreground tabular-nums">
          <Money amount={giftCard.amount_remaining} currency={giftCard.currency} />
        </span>
        {giftCard.created_by && (
          <>
            <span>{t('admin.pages.promotions.gift_cards.usage.issued_by')}</span>
            <span className="text-right text-foreground">{giftCard.created_by.email}</span>
          </>
        )}
      </div>
    </Item>
  )
}
