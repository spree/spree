import { zodResolver } from '@hookform/resolvers/zod'
import type {
  Customer,
  Promotion,
  PromotionAction,
  PromotionActionDraftParams,
  PromotionRule,
  PromotionRuleDraftParams,
  ResourceTypeDefinition,
} from '@spree/admin-sdk'
import {
  type CurrencyCode,
  formatMoney,
  MATCH_POLICIES,
  type MatchPolicy,
  toCurrencyCode,
} from '@spree/core'
import {
  Can,
  PageHeader,
  PreferencesForm,
  RecordMetadataCard,
  StoreDatePicker,
  useMoneyLocale,
} from '@spree/dashboard-core'
import { Alert, AlertDescription, DropdownMenuItem, Item, useConfirm } from '@spree/dashboard-ui'
import { CircleAlertIcon, PlusIcon, SparklesIcon, TrashIcon } from '@spree/dashboard-ui/icons'
import i18n from 'i18next'
import { useEffect, useState } from 'react'
import {
  Controller,
  FormProvider,
  type UseFormReturn,
  useFieldArray,
  useForm,
} from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { TypePickerSheet } from '../type-picker-sheet'
import { EditorShell } from './editor-shell'
import './register'
import {
  adminClient,
  ExportRecordButton,
  extensionFormValues,
  extensionSubmitValues,
  formatStoreDateTime,
  mapSpreeErrorsToForm,
  Slot,
  Subject,
  typeLabel,
  useCountryDisplayName,
  usePermissions,
  useStore,
} from '@spree/dashboard-core'
import {
  ActiveBadge,
  Badge,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  Field,
  FieldDescription,
  FieldError,
  FieldGroup,
  FieldLabel,
  Input,
  ResourceLayout,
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
  Textarea,
  toastManager,
} from '@spree/dashboard-ui'
import { optionValueLabel } from '../../../hooks/use-option-types'
import { usePromotionCouponCodes, usePromotionRuleTypes } from '../../../hooks/use-promotions'
import { normalizeCalculatorType } from '../../../lib/promotion-calculator-type'
import { actionForOffer, missingFromOffer, offerOf, offerValue } from '../../../lib/promotion-offer'
import {
  PROMOTION_DEFAULTS,
  PROMOTION_KINDS,
  type PromotionFormValues,
  type PromotionKind,
  promotionFormSchema,
} from '../../../schemas/promotion'
import { ChoiceCardPicker } from '../choice-card-picker'
import { DraftCustomFieldsCard, useCustomFieldsDraft } from '../custom-fields/custom-fields-inline'
import {
  DiscountPicker,
  DiscountSettings,
  useHasOwnEditor,
  useOfferCatalog,
} from './discount-fields'
import { DiscountSheet } from './discount-sheet'
import {
  actionDraftFromAction,
  actionDraftToPayload,
  newLocalId,
  type PromotionActionFormDraft,
  type PromotionRuleEditorContext,
  type PromotionRuleFormDraft,
  ruleDraftFromRule,
  ruleDraftFromType,
  ruleDraftToPayload,
  ruleFormSlot,
} from './types'

// =============================================================================
// Types
// =============================================================================

/**
 * Form values for the unified promotion form. Both create and edit use the
 * same shape; the create page sends the full set on POST, the edit page
 * sends the full set on PATCH.
 *
 * Trigger fields (kind/code/multi_codes/number_of_codes/code_prefix) are
 * editable in create mode and locked in edit mode (the server doesn't
 * accept changes to them after creation — see `permitted_params` in
 * Spree::Api::V3::Admin::PromotionsController).
 */
export type { PromotionFormValues } from '../../../schemas/promotion'

export interface PromotionFormPayload {
  name: string
  description: string | null
  starts_at: string | null
  expires_at: string | null
  usage_limit: number | null
  match_policy: MatchPolicy
  rules: PromotionRuleDraftParams[]
  actions: PromotionActionDraftParams[]
  /** Only sent in create mode — server rejects these on update. */
  kind?: PromotionKind
  code?: string | null
  multi_codes?: boolean
  number_of_codes?: number | null
  code_prefix?: string | null
}

interface PromotionFormProps {
  mode: 'create' | 'edit'
  /** Existing promotion (edit mode only) — drives the trigger summary card. */
  promotion?: Promotion
  /** Existing rules (edit mode only). */
  initialRules?: PromotionRule[]
  /** Existing actions (edit mode only). */
  initialActions?: PromotionAction[]
  /** Called when the user clicks Save / Create. */
  onSubmit: (payload: PromotionFormPayload) => Promise<void>
  /** Optional — when provided in edit mode, shows a Delete button in the header. */
  onDelete?: () => void
  /** True while the delete mutation is in-flight (for button disabled state). */
  deletePending?: boolean
}

/**
 * Localized label for a coupon code's API `state` (`used`, `partially_used`,
 * …), falling back to the raw state for any value without a translation.
 */
function couponStateLabel(state: string | null | undefined): string {
  if (!state) return i18n.t('admin.promotions.coupon_codes.used')
  const key = `admin.promotions.coupon_codes.states.${state}`
  return i18n.exists(key) ? i18n.t(key) : state
}

// =============================================================================
// Root component
// =============================================================================

export function PromotionForm({
  mode,
  promotion,
  initialRules,
  initialActions,
  onSubmit,
  onDelete,
  deletePending = false,
}: PromotionFormProps) {
  const { t } = useTranslation()
  const { permissions } = usePermissions()
  // `Can` is a component, and the header takes a callback rather than markup —
  // so the same permission is checked as a predicate here.
  const canDelete = permissions.can('destroy', Subject.Promotion)
  const form = useForm<PromotionFormValues>({
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    resolver: zodResolver(promotionFormSchema) as any,
    defaultValues: { ...PROMOTION_DEFAULTS, ...extensionFormValues('promotion', null) },
  })

  // Edit only: a promotion being created has no id to hang values on yet.
  const customFields = useCustomFieldsDraft(
    'promotion',
    mode === 'edit' ? (promotion?.id ?? '') : '',
  )

  const rulesArray = useFieldArray({ control: form.control, name: 'rules', keyName: '_key' })
  const actionsArray = useFieldArray({ control: form.control, name: 'actions', keyName: '_key' })

  // Hydrate edit mode once all three queries have settled. Re-runs after
  // a successful submit because the queries are invalidated.
  // biome-ignore lint/correctness/useExhaustiveDependencies: form is stable
  useEffect(() => {
    if (mode !== 'edit') return
    if (!promotion || !initialRules || !initialActions) return
    form.reset({
      name: promotion.name,
      description: promotion.description ?? '',
      kind: promotion.kind as PromotionKind,
      code: promotion.code ?? '',
      multi_codes: promotion.multi_codes,
      number_of_codes: promotion.number_of_codes ?? undefined,
      code_prefix: promotion.code_prefix ?? '',
      starts_at: promotion.starts_at ?? '',
      expires_at: promotion.expires_at ?? '',
      usage_limit: promotion.usage_limit ?? undefined,
      match_policy: promotion.match_policy,
      rules: initialRules.map(ruleDraftFromRule),
      actions: initialActions.map(actionDraftFromAction),
      ...extensionFormValues('promotion', promotion),
    })
  }, [mode, promotion, initialRules, initialActions])

  async function handleSubmit(values: PromotionFormValues) {
    const payload: PromotionFormPayload = {
      // Raw form state, not `values`: the Zod parse strips keys the schema
      // doesn't know, which is every field a slot widget registered.
      ...extensionSubmitValues('promotion', form),
      name: values.name,
      description: values.description?.length ? values.description : null,
      starts_at: values.starts_at || null,
      expires_at: values.expires_at || null,
      usage_limit: values.usage_limit ?? null,
      match_policy: values.match_policy,
      rules: values.rules.map(ruleDraftToPayload),
      actions: values.actions.map(actionDraftToPayload),
    }
    if (mode === 'create') {
      Object.assign(payload, couponFieldsForKind(values))
    }
    try {
      // The promotion saves first and is marked clean, so a retry after a
      // failed custom field save sends only the custom fields — the rule and
      // action sets would otherwise be submitted again. A failed save keeps
      // its edits and names the fields itself.
      const savesRecord = mode === 'create' || form.formState.isDirty
      if (savesRecord) {
        await onSubmit(payload)
        if (mode === 'edit') form.reset(form.getValues())
      }
      const savesCustomFields = customFields.isDirty
      // The promotion's own save toasts; a custom-field-only save has to say so.
      if ((await customFields.save()) && savesCustomFields && !savesRecord) {
        toastManager.add({ type: 'success', title: t('admin.messages.promotion_saved') })
      }
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  const isLoading = mode === 'edit' && (!promotion || !initialRules || !initialActions)
  if (isLoading) {
    return (
      <ResourceLayout
        header={<PageHeader title={t('admin.common.loading')} backTo="promotions" />}
        main={
          <div className="text-base text-muted-foreground">
            {t('admin.pages.promotions.loading')}
          </div>
        }
      />
    )
  }

  return (
    // FormProvider exposes the form to `promotion.form_sidebar` widgets, so
    // inputs bound via `useHostForm()` save with this page.
    <FormProvider {...form}>
      <form onSubmit={form.handleSubmit(handleSubmit)}>
        <ResourceLayout
          header={
            <PageHeader
              title={
                mode === 'create' ? t('admin.pages.promotions.new_title') : (promotion?.name ?? '')
              }
              backTo="promotions"
              // Delete lives in the more-actions menu, not beside Save: a
              // destructive action next to the primary one is easy to hit by
              // mistake, and the menu is where every other record page puts it.
              // `destructiveItems` rather than `onDelete`: the caller already runs
              // its own confirm, naming the promotion being deleted, and
              // `onDelete` would stack the header's generic prompt in front of it.
              destructiveItems={
                mode === 'edit' && onDelete && canDelete ? (
                  <DropdownMenuItem
                    variant="destructive"
                    disabled={deletePending}
                    onClick={onDelete}
                  >
                    {t('admin.actions.delete')}
                  </DropdownMenuItem>
                ) : undefined
              }
              jsonPreview={
                mode === 'edit' && promotion
                  ? {
                      title: `Promotion ${promotion.name}`,
                      fetch: () => adminClient.promotions.get(promotion.id),
                      endpoint: `/api/v3/admin/promotions/${promotion.id}`,
                    }
                  : undefined
              }
              actions={
                <div className="flex gap-2">
                  <Button
                    type="submit"
                    disabled={
                      form.formState.isSubmitting ||
                      (mode === 'edit' && !form.formState.isDirty && !customFields.isDirty)
                    }
                  >
                    {form.formState.isSubmitting
                      ? mode === 'create'
                        ? t('admin.actions.creating')
                        : t('admin.actions.saving')
                      : mode === 'create'
                        ? t('admin.pages.promotions.create_cta')
                        : t('admin.actions.save')}
                  </Button>
                </div>
              }
            />
          }
          main={
            <>
              {form.formState.errors.root?.message && (
                <Alert variant="destructive">
                  <CircleAlertIcon />
                  <AlertDescription>{form.formState.errors.root.message}</AlertDescription>
                </Alert>
              )}
              <ActionsCard form={form} actionsArray={actionsArray} />
              <TriggerCard mode={mode} form={form} promotion={promotion} />
              <RulesCard
                form={form}
                rulesArray={rulesArray}
                matchPolicy={form.watch('match_policy')}
              />
              <ScheduleCard form={form} />
              {mode === 'edit' && <DraftCustomFieldsCard draft={customFields} hideWhenEmpty />}
              {promotion && <RecordMetadataCard metadata={promotion.metadata} />}
            </>
          }
          sidebar={
            <>
              <BasicsCard form={form} />
              <SummaryCard form={form} />
              <Slot name="promotion.form_sidebar" context={{ promotion, mode }} />
            </>
          }
        />
      </form>
    </FormProvider>
  )
}

// =============================================================================
// Sidebar cards
// =============================================================================

function BasicsCard({ form }: { form: UseFormReturn<PromotionFormValues> }) {
  const { t } = useTranslation()
  const { errors } = form.formState
  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.promotions.basics_card.title')}</CardTitle>
      </CardHeader>
      <CardContent>
        <FieldGroup>
          <Field>
            <FieldLabel htmlFor="name">{t('admin.fields.name.label')}</FieldLabel>
            <Input
              id="name"
              placeholder={t('admin.fields.promotion.name.placeholder')}
              aria-invalid={!!errors.name || undefined}
              {...form.register('name')}
            />
            <FieldDescription>{t('admin.promotions.basics_card.name_help')}</FieldDescription>
            <FieldError errors={[errors.name]} />
          </Field>
          <Field>
            <FieldLabel htmlFor="description">{t('admin.fields.description.label')}</FieldLabel>
            <Textarea
              id="description"
              rows={3}
              placeholder={t('admin.fields.promotion.description.placeholder')}
              aria-invalid={!!errors.description || undefined}
              {...form.register('description')}
            />
            <FieldError errors={[errors.description]} />
          </Field>
        </FieldGroup>
      </CardContent>
    </Card>
  )
}

function TriggerCard({
  mode,
  form,
  promotion,
}: {
  mode: 'create' | 'edit'
  form: UseFormReturn<PromotionFormValues>
  promotion?: Promotion
}) {
  const { t } = useTranslation()
  const { errors } = form.formState
  const kind = form.watch('kind')
  const multiCodes = form.watch('multi_codes')

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.promotions.trigger_card.title')}</CardTitle>
      </CardHeader>
      <CardContent>
        {mode === 'edit' && promotion ? (
          <ReadOnlyTriggerSummary promotion={promotion} />
        ) : (
          <FieldGroup>
            <Controller
              name="kind"
              control={form.control}
              render={({ field }) => (
                <ChoiceCardPicker
                  columns={2}
                  options={PROMOTION_KINDS.map((value) => ({
                    value,
                    label: t(`admin.promotions.kinds.${value}`),
                    description: t(`admin.promotions.kind_help.${value}`),
                  }))}
                  value={field.value}
                  onChange={field.onChange}
                />
              )}
            />

            {kind === 'coupon_code' && (
              <>
                <Field>
                  <div className="flex items-start justify-between gap-4">
                    <div className="flex flex-col">
                      <FieldLabel htmlFor="multi_codes" className="cursor-pointer">
                        {t('admin.fields.promotion.multi_codes.label')}
                      </FieldLabel>
                      <span className="text-xs text-muted-foreground">
                        {t('admin.fields.promotion.multi_codes.help')}
                      </span>
                    </div>
                    <Controller
                      name="multi_codes"
                      control={form.control}
                      render={({ field }) => (
                        <Switch
                          id="multi_codes"
                          checked={!!field.value}
                          onCheckedChange={field.onChange}
                        />
                      )}
                    />
                  </div>
                </Field>

                {!multiCodes ? (
                  <Field>
                    <FieldLabel htmlFor="code">{t('admin.fields.code.label')}</FieldLabel>
                    <div className="flex items-center gap-2">
                      <Input
                        id="code"
                        placeholder={t('admin.fields.promotion.code.placeholder')}
                        aria-invalid={!!errors.code || undefined}
                        {...form.register('code')}
                      />
                      <Button
                        type="button"
                        variant="outline"
                        size="sm"
                        onClick={() => {
                          // Clear any "required" error left from a prior submit so the field
                          // doesn't stay red after we fill it in.
                          form.setValue('code', randomCouponCode(), { shouldDirty: true })
                          form.clearErrors('code')
                        }}
                        title={t('admin.promotions.generate_code.title')}
                      >
                        <SparklesIcon className="size-4" />
                        {t('admin.actions.generate')}
                      </Button>
                    </div>
                    <FieldError errors={[errors.code]} />
                  </Field>
                ) : (
                  <>
                    <Field>
                      <FieldLabel htmlFor="number_of_codes">
                        {t('admin.fields.promotion.number_of_codes.label')}
                      </FieldLabel>
                      <Input
                        id="number_of_codes"
                        type="number"
                        min={1}
                        placeholder={t('admin.fields.promotion.number_of_codes.placeholder')}
                        aria-invalid={!!errors.number_of_codes || undefined}
                        {...form.register('number_of_codes')}
                      />
                      <FieldError errors={[errors.number_of_codes]} />
                    </Field>
                    <Field>
                      <FieldLabel htmlFor="code_prefix">
                        {t('admin.fields.promotion.code_prefix.label')}
                      </FieldLabel>
                      <Input
                        id="code_prefix"
                        placeholder={t('admin.fields.promotion.code_prefix.placeholder')}
                        aria-invalid={!!errors.code_prefix || undefined}
                        {...form.register('code_prefix')}
                      />
                      <p className="text-xs text-muted-foreground">
                        {t('admin.fields.promotion.code_prefix.help')}
                      </p>
                      <FieldError errors={[errors.code_prefix]} />
                    </Field>
                  </>
                )}
              </>
            )}
          </FieldGroup>
        )}
      </CardContent>
    </Card>
  )
}

function ReadOnlyTriggerSummary({ promotion }: { promotion: Promotion }) {
  const { t } = useTranslation()
  const [codesOpen, setCodesOpen] = useState(false)

  return (
    <div className="space-y-2 text-base">
      {promotion.kind === 'automatic' ? (
        <Badge variant="outline">{t('admin.promotions.kinds.automatic')}</Badge>
      ) : promotion.multi_codes ? (
        <div className="space-y-2">
          <div>
            {promotion.code_prefix
              ? t('admin.promotions.trigger_summary.multi_code_with_prefix', {
                  count: promotion.number_of_codes ?? 0,
                  prefix: promotion.code_prefix,
                })
              : t('admin.promotions.trigger_summary.multi_code', {
                  count: promotion.number_of_codes ?? 0,
                })}
          </div>
          <Button type="button" variant="outline" size="sm" onClick={() => setCodesOpen(true)}>
            {t('admin.promotions.trigger_summary.show_codes')}
          </Button>
          {codesOpen && (
            <CouponCodesSheet
              promotionId={promotion.id}
              open
              onOpenChange={(o) => !o && setCodesOpen(false)}
            />
          )}
        </div>
      ) : (
        <div>
          {t('admin.promotions.trigger_summary.single_code')}{' '}
          <code className="rounded bg-muted px-1 py-0.5 text-xs">
            {promotion.code?.toUpperCase() || '—'}
          </code>
        </div>
      )}
      <p className="text-xs text-muted-foreground">
        {t('admin.promotions.trigger_summary.locked_help')}
      </p>
    </div>
  )
}

function ScheduleCard({ form }: { form: UseFormReturn<PromotionFormValues> }) {
  const { t } = useTranslation()
  const { errors } = form.formState
  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.promotions.schedule_card.title')}</CardTitle>
      </CardHeader>
      <CardContent>
        <FieldGroup>
          <div className="grid gap-4 sm:grid-cols-2">
            <Field>
              <FieldLabel htmlFor="promo-starts-at">{t('admin.fields.starts_at.label')}</FieldLabel>
              <Controller
                name="starts_at"
                control={form.control}
                render={({ field }) => (
                  <StoreDatePicker
                    value={field.value || null}
                    onChange={(next) => field.onChange(next ?? '')}
                    placeholder={t('admin.fields.promotion.starts_at.placeholder')}
                    includeTime
                  />
                )}
              />
            </Field>
            <Field>
              <FieldLabel htmlFor="promo-expires-at">
                {t('admin.fields.expires_at.label')}
              </FieldLabel>
              <Controller
                name="expires_at"
                control={form.control}
                render={({ field }) => (
                  <StoreDatePicker
                    value={field.value || null}
                    onChange={(next) => field.onChange(next ?? '')}
                    placeholder={t('admin.fields.promotion.expires_at.placeholder')}
                    includeTime
                  />
                )}
              />
              <FieldError errors={[errors.expires_at]} />
            </Field>
          </div>
          <Field>
            <FieldLabel htmlFor="usage_limit">
              {t('admin.fields.promotion.usage_limit.label')}
            </FieldLabel>
            <Input
              id="usage_limit"
              type="number"
              min={1}
              placeholder={t('admin.fields.promotion.usage_limit.placeholder')}
              aria-invalid={!!errors.usage_limit || undefined}
              {...form.register('usage_limit')}
            />
            <FieldError errors={[errors.usage_limit]} />
          </Field>
        </FieldGroup>
      </CardContent>
    </Card>
  )
}

/** The promotion read back in plain lines, as it stands in the form. */
function SummaryCard({ form }: { form: UseFormReturn<PromotionFormValues> }) {
  const { t } = useTranslation()
  const { timezone } = useStore()
  const discountText = useDiscountText()
  const values = form.watch()
  const { data: ruleTypes } = usePromotionRuleTypes()

  function codeLine(): string {
    if (values.kind === 'automatic') return t('admin.promotions.summary_card.automatic')
    if (values.multi_codes) return t('admin.promotions.summary_card.unique_codes')
    return values.code
      ? t('admin.promotions.summary_card.with_code', { code: values.code.toUpperCase() })
      : t('admin.promotions.summary_card.with_any_code')
  }

  const date = (iso: string) => formatStoreDateTime(iso, timezone)

  return (
    <Card data-testid="promotion-summary">
      <CardHeader>
        <CardTitle>{t('admin.promotions.summary_card.title')}</CardTitle>
      </CardHeader>
      <CardContent className="flex flex-col gap-3 text-base">
        {values.actions.length === 0 ? (
          <p className="text-muted-foreground">{t('admin.promotions.summary_card.no_offer')}</p>
        ) : (
          <ul className="flex flex-col gap-1 font-medium">
            {values.actions.map((action) => (
              <li key={action._localId}>{discountText(action).title}</li>
            ))}
          </ul>
        )}
        <p>{codeLine()}</p>
        {values.rules.length === 0 ? (
          <p>{t('admin.promotions.summary_card.everyone')}</p>
        ) : (
          <ul className="flex flex-col gap-1">
            {values.rules.map((rule) => (
              <li key={rule._localId}>
                {typeLabel(
                  'promotion_rule',
                  rule.type,
                  ruleTypes?.data.find((type) => type.type === rule.type)?.label,
                )}
                <RuleSummary draft={rule} />
              </li>
            ))}
          </ul>
        )}
        <p>
          {values.starts_at
            ? t('admin.promotions.summary_card.starts', { date: date(values.starts_at) })
            : t('admin.promotions.summary_card.starts_now')}
          {' · '}
          {values.expires_at
            ? t('admin.promotions.summary_card.ends', { date: date(values.expires_at) })
            : t('admin.promotions.summary_card.no_end')}
        </p>
        <p>
          {values.usage_limit
            ? t('admin.promotions.summary_card.usage_limit', { limit: values.usage_limit })
            : t('admin.promotions.summary_card.no_usage_limit')}
        </p>
      </CardContent>
    </Card>
  )
}

// =============================================================================
// Main column — Rules
// =============================================================================

type RulesArray = ReturnType<typeof useFieldArray<PromotionFormValues, 'rules', '_key'>>
type ActionsArray = ReturnType<typeof useFieldArray<PromotionFormValues, 'actions', '_key'>>

/** Draft held in the editor until Save — nothing is appended to the form on pick. */
type RuleEditorState =
  | { mode: 'new'; draft: PromotionRuleFormDraft }
  | { mode: 'edit'; index: number }
  | null

type ActionEditorState =
  | { mode: 'new'; draft: PromotionActionFormDraft }
  | { mode: 'edit'; index: number }
  | null

/** How the add sheet sorts the rules. A rule an extension adds goes under "Other". */
const RULE_GROUPS = [
  {
    key: 'customers',
    types: ['customer', 'customer_group', 'customer_logged_in', 'first_order', 'one_use_per_user'],
  },
  { key: 'products', types: ['product', 'category', 'collection', 'tag', 'option_value'] },
  { key: 'order', types: ['item_total', 'currency'] },
  { key: 'location', types: ['channel', 'market', 'country'] },
] as const

function RulesCard({
  form,
  rulesArray,
  matchPolicy,
}: {
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  form: any
  rulesArray: RulesArray
  matchPolicy: MatchPolicy
}) {
  const { t } = useTranslation()
  const { data: typesData } = usePromotionRuleTypes()
  const { defaultCurrency } = useStore()
  const [pickerOpen, setPickerOpen] = useState(false)
  const [editorState, setEditorState] = useState<RuleEditorState>(null)

  const types = typesData?.data ?? []
  // Use `watch` for the row drafts — `rulesArray.fields` is RHF's
  // snapshot that only updates for registered inputs. Our drafts carry
  // unregistered nested data (preferences, embedded records, schema),
  // so reading from fields alone leaves the row summary stale after
  // editor saves. `watch('rules')` subscribes to the whole list.
  const watchedRules = (form.watch('rules') ?? []) as PromotionRuleFormDraft[]
  // Matching all or any is only a question once there are two rules.
  const showMatchPolicy = rulesArray.fields.length >= 2

  return (
    <Card>
      <CardHeader>
        <div className="flex flex-wrap items-start justify-between gap-3">
          <div>
            <CardTitle>{t('admin.promotions.rules_card.title')}</CardTitle>
            {showMatchPolicy && (
              <p className="text-base text-muted-foreground">
                {t(`admin.promotions.match_policies.${matchPolicy}_hint`)}
              </p>
            )}
          </div>
          {showMatchPolicy && (
            <Controller
              name="match_policy"
              control={form.control}
              render={({ field }) => {
                const items = MATCH_POLICIES.map((value) => ({
                  value,
                  label: t(`admin.promotions.match_policies.${value}`),
                }))
                return (
                  <Select items={items as never} value={field.value} onValueChange={field.onChange}>
                    <SelectTrigger id="match_policy" data-size="sm" className="w-auto">
                      <SelectValue />
                    </SelectTrigger>
                    <SelectContent>
                      {items.map((o) => (
                        <SelectItem key={o.value} value={o.value}>
                          {o.label}
                        </SelectItem>
                      ))}
                    </SelectContent>
                  </Select>
                )
              }}
            />
          )}
        </div>
      </CardHeader>
      <CardContent>
        <div className="space-y-2">
          {rulesArray.fields.length === 0 ? (
            <p className="text-base text-muted-foreground">
              {t('admin.promotions.rules_card.empty')}
            </p>
          ) : (
            rulesArray.fields.map((field, index) => (
              <RuleRow
                key={field._key}
                draft={(watchedRules[index] ?? field) as unknown as PromotionRuleFormDraft}
                definition={(typesData?.data ?? []).find(
                  (type) => type.type === (watchedRules[index] ?? field)?.type,
                )}
                onEdit={() => setEditorState({ mode: 'edit', index })}
                onRemove={() => rulesArray.remove(index)}
              />
            ))
          )}
          <Can I="create" a={Subject.PromotionRule}>
            <Button type="button" variant="outline" size="sm" onClick={() => setPickerOpen(true)}>
              <PlusIcon className="size-4" />
              {t('admin.promotions.rules_card.add_rule')}
            </Button>
          </Can>
        </div>

        {pickerOpen && (
          <TypePickerSheet
            family="promotion_rule"
            title={t('admin.promotions.rule_picker.title')}
            description={t('admin.promotions.rule_picker.description')}
            emptyMessage={t(
              types.length === 0
                ? 'admin.promotions.rule_types_empty'
                : 'admin.promotions.rule_types_all_used',
            )}
            // One rule type per promotion (backend uniqueness on `type`).
            types={types.filter((tt) => !watchedRules.some((r) => r.type === tt.type))}
            groups={RULE_GROUPS.map(({ key, types: ruleTypes }) => ({
              label: t(`admin.promotions.rule_picker.groups.${key}`),
              types: ruleTypes,
            }))}
            otherLabel={t('admin.promotions.rule_picker.groups.other')}
            open
            onOpenChange={(o) => !o && setPickerOpen(false)}
            onPicked={(type) => {
              const draft = ruleDraftFromType(type, { currency: defaultCurrency })
              setPickerOpen(false)
              setEditorState({ mode: 'new', draft })
            }}
          />
        )}

        {editorState && (
          <RuleEditSheet
            draft={
              editorState.mode === 'new'
                ? editorState.draft
                : ((watchedRules[editorState.index] ??
                    rulesArray.fields[editorState.index]) as unknown as PromotionRuleFormDraft)
            }
            types={typesData?.data ?? []}
            open
            onOpenChange={(o) => !o && setEditorState(null)}
            onSave={(next) => {
              if (editorState.mode === 'new') {
                rulesArray.append(next)
              } else {
                rulesArray.update(editorState.index, next)
              }
              setEditorState(null)
            }}
          />
        )}
      </CardContent>
    </Card>
  )
}

function RuleRow({
  draft,
  definition,
  onEdit,
  onRemove,
}: {
  draft: PromotionRuleFormDraft
  /** Catalog entry for `draft.type` — the fallback for a rule with no dashboard translation. */
  definition?: ResourceTypeDefinition
  onEdit: () => void
  onRemove: () => void
}) {
  const { t } = useTranslation()
  const confirm = useConfirm()

  async function handleRemove(e: React.MouseEvent) {
    e.stopPropagation()
    const ok = await confirm({
      title: t('admin.promotions.remove_rule_confirm.title'),
      message: t('admin.promotions.remove_rule_confirm.message'),
      variant: 'destructive',
      confirmLabel: t('admin.actions.remove'),
    })
    if (!ok) return
    onRemove()
  }

  // The row is a div, not a button, so the trash <Button> below can be a
  // valid sibling. The "edit" area is its own <button> spanning the
  // label/summary slot; trash is the second column.
  return (
    <Item variant="outline" className="items-stretch gap-0 p-0 hover:bg-muted">
      <button
        type="button"
        onClick={onEdit}
        className="min-w-0 flex-1 rounded-s-card px-5 py-3.5 text-left outline-none focus-visible:shadow-field-focus"
      >
        <div className="text-base font-medium">
          {typeLabel('promotion_rule', draft.type, definition?.label)}
        </div>
        <RuleSummary draft={draft} />
      </button>
      <Can I="destroy" a={Subject.PromotionRule}>
        <div className="flex items-center pe-3">
          <Button type="button" size="icon-xs" variant="destructive-ghost" onClick={handleRemove}>
            <TrashIcon className="size-4" />
            {/* "Remove rule", not "Remove": the confirm dialog this opens has
                its own Remove button, and two identical names in one view is
                ambiguous for screen readers and test locators alike. */}
            <span className="sr-only">{t('admin.actions.remove_rule')}</span>
          </Button>
        </div>
      </Can>
    </Item>
  )
}

function RuleSummary({ draft }: { draft: PromotionRuleFormDraft }) {
  const { t } = useTranslation()
  const { defaultCurrency } = useStore()
  const locale = useMoneyLocale()
  const countryName = useCountryDisplayName()
  const parts: string[] = []
  const products = nameList(draft.products)
  const categories = nameList(draft.categories)
  const collections = nameList(draft.collections)
  const customers = nameList(draft.customers, customerLabel)
  const groups = nameList(draft.customer_groups)
  const countries = nameList(draft.countries, countryName)
  const channels = nameList(draft.channels)
  const markets = nameList(draft.markets)
  const optionValues = nameList(draft.option_values, optionValueLabel)

  if (products) parts.push(products)
  else if (draft.product_ids?.length)
    parts.push(
      t('admin.promotions.rule_summary.product_count', { count: draft.product_ids.length }),
    )

  if (categories) parts.push(categories)
  else if (draft.category_ids?.length)
    parts.push(
      t('admin.promotions.rule_summary.category_count', { count: draft.category_ids.length }),
    )

  if (collections) parts.push(collections)
  else if (draft.collection_ids?.length)
    parts.push(
      t('admin.promotions.rule_summary.collection_count', { count: draft.collection_ids.length }),
    )

  if (customers) parts.push(customers)
  else if (draft.customer_ids?.length)
    parts.push(
      t('admin.promotions.rule_summary.customer_count', { count: draft.customer_ids.length }),
    )

  if (groups) parts.push(groups)
  if (countries) parts.push(countries)
  if (channels) parts.push(channels)
  if (markets) parts.push(markets)
  if (optionValues) parts.push(optionValues)

  // Fallback for preference-only rules (Currency, ItemTotal, FirstOrder,
  // OneUsePerUser, UserLoggedIn, OptionValue, …) — these don't carry
  // embedded records, just a `preferences` hash. Format each value so
  // drafts that haven't been saved yet still get a useful row preview.
  const prefSummary =
    draft.type === 'item_total'
      ? orderTotalSummary(draft.preferences, defaultCurrency, locale)
      : formatPreferencesSummary(draft)
  if (prefSummary) parts.push(prefSummary)

  if (parts.length === 0) return null
  return <div className="truncate text-xs text-muted-foreground">{parts.join(' · ')}</div>
}

const RULE_PREFS_SHOWN_ELSEWHERE = new Set([
  'match_policy', // shown in the rules card header
  'customer_group_ids', // surfaced via `customer_groups` records
  'country_codes', // surfaced via `countries` records
  'country_id',
  'country_code',
  'channel_ids', // surfaced via `channels` records
  'market_ids', // surfaced via `markets` records
  'eligible_values', // surfaced via `option_values` records
])

/** An order total rule as limits — "$50.00 or more · Under $100.00". */
function orderTotalSummary(
  preferences: Record<string, unknown> | undefined,
  storeCurrency: CurrencyCode,
  locale: string,
): string | null {
  const currency = toCurrencyCode(preferences?.currency) ?? storeCurrency
  const limit = (value: unknown, key: string) => {
    if (value === null || value === undefined || value === '') return null
    return i18n.t(`admin.promotions.rule_summary.${key}`, {
      amount: formatMoney(String(value), currency, locale) || String(value),
    })
  }
  const parts = [
    limit(
      preferences?.amount_min,
      preferences?.operator_min === 'gte' ? 'total_from' : 'total_over',
    ),
    limit(
      preferences?.amount_max,
      preferences?.operator_max === 'lte' ? 'total_up_to' : 'total_under',
    ),
  ].filter(Boolean)
  return parts.length > 0 ? parts.join(' · ') : null
}

function formatPreferencesSummary(draft: PromotionRuleFormDraft): string | null {
  const prefs = draft.preferences
  if (!prefs) return null

  const pairs: string[] = []
  for (const [key, value] of Object.entries(prefs)) {
    if (RULE_PREFS_SHOWN_ELSEWHERE.has(key)) continue
    if (value === null || value === undefined || value === '') continue
    if (Array.isArray(value) && value.length === 0) continue
    pairs.push(`${humanize(key)}: ${formatPreferenceValue(value)}`)
  }
  return pairs.length > 0 ? pairs.join(', ') : null
}

function formatPreferenceValue(value: unknown): string {
  if (Array.isArray(value)) return value.join(', ')
  if (typeof value === 'boolean')
    return value ? i18n.t('admin.common.yes') : i18n.t('admin.common.no')
  return String(value)
}

function humanize(key: string): string {
  const spaced = key.replace(/_/g, ' ').trim()
  return spaced.charAt(0).toUpperCase() + spaced.slice(1)
}

/**
 * Joins up to 3 names; collapses the tail into "+N more". Returns null
 * when the list is missing or empty so the caller can fall back to a
 * count-based summary built from `*_ids`.
 */
function nameList<T>(
  items: T[] | undefined,
  getLabel: (item: T) => string = defaultLabel,
): string | null {
  if (!items?.length) return null
  const labels = items.map(getLabel).filter(Boolean)
  if (labels.length === 0) return null
  if (labels.length <= 3) return labels.join(', ')
  return `${labels.slice(0, 3).join(', ')} +${labels.length - 3} more`
}

function defaultLabel(o: unknown): string {
  if (
    o &&
    typeof o === 'object' &&
    'name' in o &&
    typeof (o as { name: unknown }).name === 'string'
  ) {
    return (o as { name: string }).name
  }
  return ''
}

function customerLabel(c: Customer): string {
  return c.full_name || c.email || ''
}

function RuleEditSheet({
  draft,
  types,
  open,
  onOpenChange,
  onSave,
}: {
  draft: PromotionRuleFormDraft
  /** The rule catalog — its copy is the fallback for a type with no dashboard translation. */
  types: ResourceTypeDefinition[]
  open: boolean
  onOpenChange: (open: boolean) => void
  onSave: (next: PromotionRuleFormDraft) => void
}) {
  const { t } = useTranslation()
  const onClose = () => onOpenChange(false)
  const ctx: PromotionRuleEditorContext = { draft, onSave, onClose }

  return (
    <Sheet open={open} onOpenChange={onOpenChange}>
      <SheetContent>
        <SheetHeader>
          <SheetTitle>
            {typeLabel(
              'promotion_rule',
              draft.type,
              types.find((type) => type.type === draft.type)?.label,
            )}
          </SheetTitle>
          <SheetDescription>{t('admin.promotions.rule_edit.description')}</SheetDescription>
        </SheetHeader>
        <Slot
          name={ruleFormSlot(draft.type)}
          context={ctx}
          fallback={<DefaultRuleEditor {...ctx} />}
        />
      </SheetContent>
    </Sheet>
  )
}

function DefaultRuleEditor({ draft, onSave, onClose }: PromotionRuleEditorContext) {
  const { t } = useTranslation()
  const [values, setValues] = useState<Record<string, unknown>>(() => {
    const preferences = draft.preferences ?? {}
    if (draft.type !== 'item_total') return preferences

    return {
      ...preferences,
      operator_min: preferences.operator_min === 'gte' ? 'gte' : 'gt',
      operator_max: preferences.operator_max === 'lte' ? 'lte' : 'lt',
    }
  })
  const { data: typesData } = usePromotionRuleTypes()
  const schema = typesData?.data.find((type) => type.type === draft.type)?.schema
  const ruleSchema =
    draft.type === 'item_total' && schema
      ? {
          ...schema,
          properties: {
            ...schema.properties,
            operator_min: {
              ...(schema.properties.operator_min ?? { type: 'string' }),
              default: 'gt',
              enum: ['gt', 'gte'],
            },
            operator_max: {
              ...(schema.properties.operator_max ?? { type: 'string' }),
              default: 'lt',
              enum: ['lt', 'lte'],
            },
          },
        }
      : schema
  const hasPreferences = Object.keys(ruleSchema?.properties ?? {}).length > 0

  function handleSave() {
    onSave({ ...draft, preferences: values })
    onClose()
  }

  return (
    <EditorShell
      onSave={handleSave}
      onCancel={onClose}
      pending={false}
      saveLabel={hasPreferences ? undefined : t('admin.actions.add')}
    >
      {hasPreferences ? (
        <PreferencesForm schema={ruleSchema} values={values} onChange={setValues} />
      ) : (
        <p className="text-base text-muted-foreground">
          {t('admin.promotions.rule_edit.no_options')}
        </p>
      )}
    </EditorShell>
  )
}

// =============================================================================
// Main column — Actions
// =============================================================================

function ActionsCard({
  form,
  actionsArray,
}: {
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  form: any
  actionsArray: ActionsArray
}) {
  const { t } = useTranslation()
  const { defaultCurrency } = useStore()
  const [editorState, setEditorState] = useState<ActionEditorState>(null)

  // See `RulesCard` — read row drafts from `watch` so unregistered
  // nested fields (preferences, calculator, line_items) stay fresh
  // after editor saves.
  const watchedActions = (form.watch('actions') ?? []) as PromotionActionFormDraft[]

  const confirm = useConfirm()

  // Drafts hold nested data no input registers, so each change writes the row.
  function setAction(index: number, next: PromotionActionFormDraft) {
    form.setValue(`actions.${index}`, next, {
      shouldDirty: true,
      shouldValidate: form.formState.isSubmitted,
    })
  }

  // One discount is chosen and set right here. Several are listed instead.
  const single = watchedActions.length === 1 ? watchedActions[0] : undefined
  const hasOwnEditor = useHasOwnEditor(single?.type)
  // Nothing has been entered yet, so the discount being added takes its place.
  const replacesSingle = !!single && missingFromOffer(single) !== null

  async function removeAction(index: number) {
    const ok = await confirm({
      title: t('admin.promotions.remove_action_confirm.title'),
      message: t('admin.promotions.remove_action_confirm.message'),
      variant: 'destructive',
      confirmLabel: t('admin.actions.remove'),
    })
    if (ok) actionsArray.remove(index)
  }

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.promotions.actions_card.title')}</CardTitle>
      </CardHeader>
      <CardContent>
        <div className="space-y-4">
          {watchedActions.length < 2 ? (
            <DiscountPicker
              action={single}
              onChange={(next) =>
                single ? setAction(0, next) : actionsArray.append(next, { shouldFocus: false })
              }
            />
          ) : (
            <div className="space-y-2">
              {actionsArray.fields.map((field, index) => (
                <ActionRow
                  key={field._key}
                  draft={(watchedActions[index] ?? field) as unknown as PromotionActionFormDraft}
                  error={form.formState.errors.actions?.[index]?.calculator}
                  onEdit={() => setEditorState({ mode: 'edit', index })}
                  onRemove={() => removeAction(index)}
                />
              ))}
            </div>
          )}
          {single &&
            (hasOwnEditor ? (
              <div className="flex flex-col items-start gap-2">
                <Button
                  type="button"
                  variant="outline"
                  size="sm"
                  onClick={() => setEditorState({ mode: 'edit', index: 0 })}
                >
                  {t('admin.promotions.offer_card.set_up')}
                </Button>
                <FieldError errors={[form.formState.errors.actions?.[0]?.calculator]} />
              </div>
            ) : (
              <DiscountSettings
                action={single}
                // The sheet for a further discount can be open over these fields.
                idPrefix="offer-"
                error={form.formState.errors.actions?.[0]?.calculator}
                onChange={(next) => setAction(0, next)}
              />
            ))}
          {watchedActions.length > 0 && (
            <Can I="create" a={Subject.PromotionAction}>
              <Button
                type="button"
                variant="outline"
                className="w-full"
                onClick={() =>
                  setEditorState({
                    mode: 'new',
                    draft: actionForOffer(
                      { kind: 'percent', scope: 'order' },
                      { currency: defaultCurrency, localId: newLocalId() },
                    ),
                  })
                }
              >
                <PlusIcon className="size-4" />
                {t('admin.promotions.actions_card.add_action')}
              </Button>
            </Can>
          )}
        </div>

        {editorState && (
          <DiscountSheet
            draft={
              editorState.mode === 'new'
                ? editorState.draft
                : ((watchedActions[editorState.index] ??
                    actionsArray.fields[editorState.index]) as unknown as PromotionActionFormDraft)
            }
            isNew={editorState.mode === 'new'}
            onClose={() => setEditorState(null)}
            onSave={(next) => {
              if (editorState.mode === 'edit') {
                actionsArray.update(editorState.index, next)
              } else if (replacesSingle) {
                actionsArray.update(0, next)
              } else {
                actionsArray.append(next)
              }
              setEditorState(null)
            }}
          />
        )}
      </CardContent>
    </Card>
  )
}

function ActionRow({
  draft,
  error,
  onEdit,
  onRemove,
}: {
  draft: PromotionActionFormDraft
  error?: { message?: string }
  onEdit: () => void
  onRemove: () => void
}) {
  const { t } = useTranslation()
  const { title, detail } = useDiscountText()(draft)

  return (
    <Item variant="outline" className="items-stretch gap-0 p-0 hover:bg-muted">
      <button
        type="button"
        onClick={onEdit}
        className="min-w-0 flex-1 rounded-s-card px-5 py-3.5 text-left outline-none focus-visible:shadow-field-focus"
      >
        <div className="text-base font-medium">{title}</div>
        {detail && <div className="truncate text-xs text-muted-foreground">{detail}</div>}
        <FieldError errors={[error]} />
      </button>
      <Can I="destroy" a={Subject.PromotionAction}>
        <div className="flex items-center pe-3">
          <Button type="button" size="icon-xs" variant="destructive-ghost" onClick={onRemove}>
            <TrashIcon className="size-4" />
            <span className="sr-only">{t('admin.promotions.actions_card.remove')}</span>
          </Button>
        </div>
      </Can>
    </Item>
  )
}

/** How a discount reads in the summary and in the list of several: "10% off the whole order". */
function useDiscountText() {
  const { t } = useTranslation()
  const { defaultCurrency } = useStore()
  const locale = useMoneyLocale()
  const catalog = useOfferCatalog()

  return (action: PromotionActionFormDraft): { title: string; detail?: string } => {
    const { kind, scope } = offerOf(action)
    const value = offerValue(action)
    if (value && scope) {
      const shown =
        kind === 'percent'
          ? `${value.replace(/\.0+$/, '')}%`
          : formatMoney(
              value,
              toCurrencyCode(action.calculator?.preferences?.currency) ?? defaultCurrency,
              locale,
            ) || value
      return { title: t(`admin.promotions.summary_card.off_${scope}`, { value: shown }) }
    }
    if (kind.startsWith('calculator:') && scope) {
      const type = kind.slice('calculator:'.length)
      const label = catalog.calculators[scope].find(
        (calculator) => normalizeCalculatorType(calculator.type) === type,
      )?.label
      return {
        title: typeLabel('calculator', type, label),
        detail: t(`admin.promotions.offer_scopes.${scope}.label`),
      }
    }
    if (kind.startsWith('action:')) {
      const label = catalog.actions.find((type) => type.type === action.type)?.label
      return { title: typeLabel('promotion_action', action.type, label) }
    }

    const title = t(`admin.promotions.offer_kinds.${kind}.label`)
    const tiers = action.calculator?.preferences?.tiers
    if (Array.isArray(tiers)) {
      return { title, detail: t('admin.promotions.offer_card.tiers', { number: tiers.length }) }
    }
    if (kind === 'free_item') {
      const number = (action.line_items ?? []).reduce((sum, item) => sum + item.quantity, 0)
      return { title, detail: t('admin.promotions.offer_card.items', { number }) }
    }
    return { title, detail: scope && t(`admin.promotions.offer_scopes.${scope}.label`) }
  }
}

// =============================================================================
// Coupon codes (multi-code promotions only) — opened from the Trigger card
// =============================================================================

function CouponCodesSheet({
  promotionId,
  open,
  onOpenChange,
}: {
  promotionId: string
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const [page, setPage] = useState(1)
  const { data: codesData, isFetching } = usePromotionCouponCodes(promotionId, {
    limit: 50,
    page,
  })
  const codes = codesData?.data ?? []
  const totalCount = codesData?.meta?.count ?? codes.length
  const totalPages = codesData?.meta?.pages ?? 1

  return (
    <Sheet open={open} onOpenChange={onOpenChange}>
      <SheetContent className="sm:max-w-xl">
        <SheetHeader>
          <SheetTitle>{t('admin.promotions.coupon_codes.title')}</SheetTitle>
          <SheetDescription>
            {totalCount > 0
              ? t('admin.promotions.coupon_codes.description_with_count', { count: totalCount })
              : t('admin.promotions.coupon_codes.description')}
          </SheetDescription>
        </SheetHeader>

        <div className="flex min-h-0 flex-1 flex-col overflow-hidden">
          {codes.length === 0 ? (
            <p className="px-5 py-6 text-base text-muted-foreground">
              {t('admin.promotions.coupon_codes.empty')}
            </p>
          ) : (
            <div className="flex-1 overflow-y-auto">
              <Table>
                <TableHeader>
                  <TableRow>
                    <TableHead>{t('admin.fields.code.label')}</TableHead>
                    <TableHead className="w-32">{t('admin.fields.status.label')}</TableHead>
                  </TableRow>
                </TableHeader>
                <TableBody>
                  {codes.map((c) => {
                    const used = c.state && c.state !== 'unused'
                    return (
                      <TableRow key={c.id}>
                        <TableCell>
                          <code
                            className={`font-medium text-xs ${used ? 'text-muted-foreground line-through' : ''}`}
                          >
                            {c.code}
                          </code>
                        </TableCell>
                        <TableCell>
                          <ActiveBadge
                            active={!used}
                            activeLabel={t('admin.promotions.coupon_codes.unused')}
                            inactiveLabel={couponStateLabel(c.state)}
                          />
                        </TableCell>
                      </TableRow>
                    )
                  })}
                </TableBody>
              </Table>
            </div>
          )}

          {totalPages > 1 && (
            <div className="flex items-center justify-between border-t px-5 py-2">
              <span className="text-xs text-muted-foreground">
                {t('admin.common.page_of', { page, total: totalPages })}
              </span>
              <div className="flex gap-1">
                <Button
                  type="button"
                  size="sm"
                  variant="outline"
                  onClick={() => setPage((p) => Math.max(1, p - 1))}
                  disabled={page === 1 || isFetching}
                >
                  {t('admin.common.prev')}
                </Button>
                <Button
                  type="button"
                  size="sm"
                  variant="outline"
                  onClick={() => setPage((p) => Math.min(totalPages, p + 1))}
                  disabled={page === totalPages || isFetching}
                >
                  {t('admin.common.next')}
                </Button>
              </div>
            </div>
          )}
        </div>

        <SheetFooter>
          {totalCount > 0 && (
            <ExportRecordButton
              type="coupon_codes"
              searchParams={{ promotion_id_eq: promotionId }}
              label={t('admin.promotions.coupon_codes.export_csv')}
              size="default"
            />
          )}
          <Button type="button" variant="outline" onClick={() => onOpenChange(false)}>
            {t('admin.actions.close')}
          </Button>
        </SheetFooter>
      </SheetContent>
    </Sheet>
  )
}

// =============================================================================
// Helpers
// =============================================================================

/**
 * 8-char uppercase alphanumeric (digits + A–Z, excluding ambiguous 0/O/1/I/L).
 * Mirrors `Spree::Promotion#random_code`'s rough alphabet — but generated
 * client-side so the merchant sees what they're about to save before they
 * click Create.
 */
function randomCouponCode(): string {
  const alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'
  const bytes = new Uint32Array(8)
  crypto.getRandomValues(bytes)
  let out = ''
  for (const b of bytes) out += alphabet[b % alphabet.length]
  return out
}

/**
 * Server expects a coherent trigger set: automatic clears all coupon
 * fields, single-code sets `code`, multi-code sets `number_of_codes` +
 * optional prefix. Only sent on create — these fields are locked on edit.
 */
function couponFieldsForKind(values: PromotionFormValues) {
  if (values.kind !== 'coupon_code') {
    return {
      kind: 'automatic' as const,
      code: null,
      multi_codes: false,
      number_of_codes: null,
      code_prefix: null,
    }
  }
  if (values.multi_codes) {
    return {
      kind: 'coupon_code' as const,
      code: null,
      multi_codes: true,
      number_of_codes: values.number_of_codes ?? null,
      code_prefix: values.code_prefix || null,
    }
  }
  return {
    kind: 'coupon_code' as const,
    code: values.code || null,
    multi_codes: false,
    number_of_codes: null,
    code_prefix: null,
  }
}
