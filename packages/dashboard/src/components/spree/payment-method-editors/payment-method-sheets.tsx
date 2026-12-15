import { zodResolver } from '@hookform/resolvers/zod'
import type { PaymentMethod, PaymentMethodType, PreferenceSchema } from '@spree/admin-sdk'
import {
  adminClient,
  defaultPreferences,
  mapSpreeErrorsToForm,
  type PanelImport,
  RecordMetadataSection,
  Subject,
  usePermissions,
  useStore,
} from '@spree/dashboard-core'
import {
  Button,
  Separator,
  Sheet,
  SheetContent,
  SheetDescription,
  SheetFooter,
  SheetHeader,
  SheetTitle,
  Skeleton,
  useConfirm,
} from '@spree/dashboard-ui'
import { useEffect, useMemo, useRef, useState } from 'react'
import { useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import {
  useCreatePaymentMethod,
  useDeletePaymentMethod,
  usePaymentMethod,
  usePaymentMethodNames,
  usePaymentMethodTypes,
  useUpdatePaymentMethod,
} from '../../../hooks/use-payment-methods'
import {
  defaultPaymentMethodName,
  filterPaymentMethodProviderTypes,
  PAYMENT_METHOD_BASE_DEFAULTS,
  PAYMENT_METHOD_CREATE_DEFAULTS,
  paymentMethodBaseFormSchema,
  paymentMethodCreateFormSchema,
  paymentMethodValuesToCreateParams,
  paymentMethodValuesToUpdateParams,
} from '../../../schemas/payment-method'
import { DraftCustomFieldsCard, useCustomFieldsDraft } from '../custom-fields/custom-fields-inline'
import { SetupGuideLink } from '../integrations/setup-guide-link'
import { PaymentMethodForm } from './payment-method-form'
import { SavedCardsSection } from './saved-cards-section'
import type { PaymentMethodFormValues } from './types'

/** Readable provider name from its wire shorthand — `store_credit` → `Store Credit`. */
export function paymentProviderLabel(type: string) {
  return type
    .split('_')
    .map((part) => part.charAt(0).toUpperCase() + part.slice(1))
    .join(' ')
}

/**
 * Add-payment-method sheet. Pass `initialType` to open it with that provider
 * already chosen, as the integrations gallery does from a provider card.
 */
export function CreatePaymentMethodSheet({
  open,
  onOpenChange,
  initialType,
  manualOnly = false,
}: {
  open: boolean
  onOpenChange: (open: boolean) => void
  initialType?: PaymentMethodType
  /** Offers only the methods the store handles itself, not outside providers. */
  manualOnly?: boolean
}) {
  const { t } = useTranslation()
  const createMutation = useCreatePaymentMethod()
  const { data: typesResponse, isLoading: loadingTypes } = usePaymentMethodTypes()
  const providerTypes = useMemo(
    () =>
      filterPaymentMethodProviderTypes(typesResponse?.data ?? []).filter(
        (entry) => !manualOnly || !entry.third_party,
      ),
    [typesResponse, manualOnly],
  )
  // Seed `currency`-typed preferences with the store default so the merchant
  // sees and submits a real value — `CurrencySelect` only displays the
  // fallback now (it no longer commits via onChange).
  const { defaultCurrency } = useStore()
  const createDefaults: PaymentMethodFormValues = initialType
    ? { ...PAYMENT_METHOD_CREATE_DEFAULTS, type: initialType.type }
    : PAYMENT_METHOD_CREATE_DEFAULTS
  const initialPreferences = () =>
    initialType ? defaultPreferences(initialType.schema, { currency: defaultCurrency }) : {}

  const form = useForm<PaymentMethodFormValues>({
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    resolver: zodResolver(paymentMethodCreateFormSchema) as any,
    defaultValues: createDefaults,
  })

  const [preferences, setPreferences] = useState<Record<string, unknown>>(initialPreferences)
  const providerType = form.watch('type') ?? ''
  const preferenceSchema: PreferenceSchema | undefined = useMemo(
    () => providerTypes.find((t) => t.type === providerType)?.schema,
    [providerTypes, providerType],
  )
  // An outside provider is connected, as in the integrations gallery; a
  // method the store handles itself is simply created.
  const connectsProvider =
    initialType?.third_party ?? providerTypes.find((t) => t.type === providerType)?.third_party

  // Prefill the Name field from the provider, numbered past the names the
  // store already uses, once those have loaded — unless the admin typed one.
  const providerLabel =
    initialType?.label ?? providerTypes.find((t) => t.type === providerType)?.label
  const { data: takenNames } = usePaymentMethodNames(providerLabel)
  useEffect(() => {
    if (!providerLabel || !takenNames || form.getFieldState('name').isDirty) return
    form.setValue('name', defaultPaymentMethodName(providerLabel, takenNames))
  }, [providerLabel, takenNames, form])

  function handleProviderTypeChange(next: string) {
    const entry = providerTypes.find((t) => t.type === next)
    setPreferences(defaultPreferences(entry?.schema, { currency: defaultCurrency }))
  }

  async function onSubmit(values: PaymentMethodFormValues) {
    try {
      await createMutation.mutateAsync(paymentMethodValuesToCreateParams(values, preferences))
      form.reset(createDefaults)
      setPreferences(initialPreferences())
      onOpenChange(false)
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  return (
    <Sheet
      open={open}
      onOpenChange={(next) => {
        if (!next) {
          form.reset(createDefaults)
          setPreferences(initialPreferences())
        }
        onOpenChange(next)
      }}
    >
      <SheetContent>
        <SheetHeader>
          <SheetTitle>
            {initialType
              ? t('admin.payment_methods.set_up_title', { provider: initialType.label })
              : t('admin.pages.settings.payment_methods.add_sheet_title')}
          </SheetTitle>
          {!initialType && (
            <SheetDescription>{t('admin.payment_methods.create_description')}</SheetDescription>
          )}
          <SetupGuideLink
            url={providerTypes.find((entry) => entry.type === providerType)?.docs_url}
          />
        </SheetHeader>
        <form onSubmit={form.handleSubmit(onSubmit)} className="flex min-h-0 flex-1 flex-col">
          <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-4">
            {form.formState.errors.root?.message && (
              <p className="text-base text-destructive" role="alert">
                {form.formState.errors.root.message}
              </p>
            )}
            <PaymentMethodForm
              mode="create"
              form={form}
              providerTypes={providerTypes}
              loadingTypes={loadingTypes}
              preferenceSchema={preferenceSchema}
              providerType={providerType}
              paymentMethod={null}
              preferences={preferences}
              onPreferencesChange={setPreferences}
              onProviderTypeChange={handleProviderTypeChange}
              providerLocked={!!initialType}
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
                ? connectsProvider
                  ? t('admin.actions.saving')
                  : t('admin.actions.creating')
                : connectsProvider
                  ? t('admin.integrations.connect_cta')
                  : t('admin.payment_methods.create_label')}
            </Button>
          </SheetFooter>
        </form>
      </SheetContent>
    </Sheet>
  )
}

function rulesFromRecord(paymentMethod: PaymentMethod): PaymentMethodFormValues['rules'] {
  return (paymentMethod.rules ?? []).map((rule) => ({
    id: rule.id,
    type: rule.type,
    preferences: rule.preferences ?? {},
  }))
}

export function EditPaymentMethodSheet({
  id,
  open,
  onOpenChange,
  onImportCreated,
}: {
  id: string
  open: boolean
  onOpenChange: (open: boolean) => void
  /** Opens the wizard of a saved-cards import started from this sheet. */
  onImportCreated: (imp: PanelImport) => void
}) {
  const { t } = useTranslation()
  const { data: paymentMethod, isLoading } = usePaymentMethod(id)
  const updateMutation = useUpdatePaymentMethod(id)
  const customFields = useCustomFieldsDraft('payment_method', id)
  const deleteMutation = useDeletePaymentMethod()
  const confirm = useConfirm()
  const { permissions } = usePermissions()
  // The provider's preference schema comes from its `/types` entry, matched
  // by the record's `type`.
  const { data: typesData } = usePaymentMethodTypes({ enabled: open })
  const preferenceSchema = typesData?.data.find(
    (entry) => entry.type === paymentMethod?.type,
  )?.schema

  const form = useForm<PaymentMethodFormValues>({
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    resolver: zodResolver(paymentMethodBaseFormSchema) as any,
    defaultValues: PAYMENT_METHOD_BASE_DEFAULTS,
  })
  const [preferences, setPreferences] = useState<Record<string, unknown>>({})
  // Snapshot of the preferences last loaded from the server. Derive the
  // dirty state by comparing JSON shape — avoids a separate flag that
  // can drift out of sync with the actual values.
  const originalPreferencesRef = useRef<string>('{}')
  // Track the loaded record so we don't clobber in-flight edits when the
  // cache invalidates after a save.
  const loadedIdRef = useRef<string | undefined>(undefined)

  useEffect(() => {
    if (!paymentMethod || paymentMethod.id === loadedIdRef.current) return
    form.reset({
      name: paymentMethod.name,
      description: paymentMethod.description ?? '',
      storefront_visible: paymentMethod.storefront_visible ?? true,
      active: paymentMethod.active,
      capture_method: paymentMethod.capture_method ?? '',
      rules: rulesFromRecord(paymentMethod),
    })
    const initialPreferences = (paymentMethod.preferences as Record<string, unknown>) ?? {}
    setPreferences(initialPreferences)
    originalPreferencesRef.current = JSON.stringify(initialPreferences)
    loadedIdRef.current = paymentMethod.id
  }, [paymentMethod, form])

  const preferencesDirty = useMemo(
    () => JSON.stringify(preferences) !== originalPreferencesRef.current,
    [preferences],
  )

  async function onSubmit(values: PaymentMethodFormValues) {
    // Compared with what was loaded rather than read from `dirtyFields`,
    // which a field array only fills in when something subscribes to it.
    const loadedRules = JSON.stringify(form.formState.defaultValues?.rules ?? [])
    const rulesChanged = JSON.stringify(values.rules) !== loadedRules
    // `rules` replaces the whole set, so a condition someone else saved since
    // this sheet opened would be deleted without a word. Refuse instead.
    if (rulesChanged) {
      const current = await adminClient.paymentMethods.get(id, { expand: ['rules'] })
      if (JSON.stringify(rulesFromRecord(current)) !== loadedRules) {
        form.setError('root', { message: t('admin.payment_methods.conditions.changed_elsewhere') })
        return
      }
    }
    const params = paymentMethodValuesToUpdateParams(values, { rulesChanged })
    // Read from the ref rather than the memo: a retry runs before the next
    // render recomputes it.
    const prefsDirty = JSON.stringify(preferences) !== originalPreferencesRef.current
    if (prefsDirty) params.preferences = preferences
    try {
      // The record saves first and is marked clean, so a retry after a failed
      // custom field save sends only the custom fields.
      const savesRecord = form.formState.isDirty || prefsDirty
      if (savesRecord) {
        await updateMutation.mutateAsync(params)
        // The saved rules carry the ids the server gave new ones, so the next
        // save updates them rather than replacing them.
        const rules = rulesChanged
          ? rulesFromRecord(await adminClient.paymentMethods.get(id, { expand: ['rules'] }))
          : values.rules
        form.reset({ ...values, rules })
        originalPreferencesRef.current = JSON.stringify(preferences)
      }
      if (!(await customFields.save({ announce: !savesRecord }))) return
      onOpenChange(false)
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  // STI shorthand for slot lookup, e.g. `bogus`, `stripe`. The API
  // returns it on the `type` attribute (see PaymentMethodSerializer).
  const providerType = paymentMethod?.type ?? ''
  const providerLabel = paymentProviderLabel(providerType)

  async function handleDelete() {
    if (!paymentMethod) return
    const ok = await confirm({
      title: t('admin.payment_methods.delete_confirm.title'),
      message: t('admin.payment_methods.delete_confirm.message', { name: paymentMethod.name }),
      variant: 'destructive',
      confirmLabel: t('admin.actions.delete'),
    })
    if (!ok) return
    // The mutation toasts its own outcome; a failure leaves the sheet open.
    await deleteMutation
      .mutateAsync(paymentMethod.id)
      .then(() => onOpenChange(false))
      .catch(() => undefined)
  }

  return (
    <Sheet open={open} onOpenChange={onOpenChange}>
      <SheetContent>
        <SheetHeader>
          <SheetTitle>
            {paymentMethod?.name ?? t('admin.pages.settings.payment_methods.edit_sheet_title')}
          </SheetTitle>
          <SheetDescription>
            {providerLabel
              ? t('admin.payment_methods.provider_description', { provider: providerLabel })
              : t('admin.payment_methods.edit_description')}
          </SheetDescription>
          <SetupGuideLink url={paymentMethod?.docs_url} />
        </SheetHeader>
        {isLoading ? (
          <PaymentMethodFormSkeleton />
        ) : (
          <form onSubmit={form.handleSubmit(onSubmit)} className="flex min-h-0 flex-1 flex-col">
            <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-4">
              {form.formState.errors.root?.message && (
                <p className="text-base text-destructive" role="alert">
                  {form.formState.errors.root.message}
                </p>
              )}
              <PaymentMethodForm
                mode="edit"
                form={form}
                preferenceSchema={preferenceSchema}
                providerType={providerType}
                paymentMethod={paymentMethod ?? null}
                preferences={preferences}
                onPreferencesChange={setPreferences}
              />
              {paymentMethod && (
                <SavedCardsSection
                  paymentMethod={paymentMethod}
                  onImportCreated={onImportCreated}
                />
              )}
              <DraftCustomFieldsCard draft={customFields} hideWhenEmpty />
              <RecordMetadataSection metadata={paymentMethod?.metadata} />
            </div>
            <SheetFooter>
              {permissions.can('destroy', Subject.PaymentMethod) && (
                <Button
                  type="button"
                  variant="destructive-ghost"
                  className="mr-auto"
                  onClick={handleDelete}
                  disabled={form.formState.isSubmitting || deleteMutation.isPending}
                >
                  {t('admin.actions.delete')}
                </Button>
              )}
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
                  (!form.formState.isDirty && !preferencesDirty && !customFields.isDirty)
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

/** The edit form's outline while the method loads, so the sheet doesn't jump when it arrives. */
function PaymentMethodFormSkeleton() {
  const { t } = useTranslation()
  const field = (labelWidth: string, key: string) => (
    <div key={key} className="flex flex-col gap-2">
      <Skeleton className={`h-4 ${labelWidth}`} />
      <Skeleton className="h-9 w-full" />
    </div>
  )
  const toggle = (labelWidth: string, key: string) => (
    <div key={key} className="flex items-center justify-between gap-4">
      <div className="flex flex-1 flex-col gap-1.5">
        <Skeleton className={`h-4 ${labelWidth}`} />
        <Skeleton className="h-3 w-3/5" />
      </div>
      <Skeleton className="h-5 w-9 rounded-full" />
    </div>
  )

  return (
    <div role="status" aria-busy className="flex flex-col gap-6 p-4">
      <span className="sr-only">{t('admin.common.loading')}</span>
      {field('w-28', 'key')}
      {field('w-36', 'secret')}
      <Separator />
      {field('w-16', 'name')}
      <div className="flex flex-col gap-2">
        <Skeleton className="h-4 w-24" />
        <Skeleton className="h-20 w-full" />
      </div>
      {toggle('w-32', 'storefront')}
      {toggle('w-20', 'active')}
    </div>
  )
}
