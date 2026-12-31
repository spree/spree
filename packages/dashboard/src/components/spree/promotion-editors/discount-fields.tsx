import {
  filterPreferenceSchema,
  PreferencesForm,
  typeDescription,
  typeLabel,
  useSlotEntries,
  useStore,
} from '@spree/dashboard-core'
import { Button, FieldGroup } from '@spree/dashboard-ui'
import { ChevronDownIcon } from '@spree/dashboard-ui/icons'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import {
  usePromotionActionCalculators,
  usePromotionActionTypes,
} from '../../../hooks/use-promotions'
import { normalizeCalculatorType } from '../../../lib/promotion-calculator-type'
import {
  actionForOffer,
  COMMON_OFFER_KINDS,
  isBuiltInCalculator,
  MORE_OFFER_KINDS,
  type Offer,
  type OfferCatalog,
  type OfferKind,
  offerOf,
  offerValueKey,
  SCOPE_ACTION_TYPES,
  scopesOf,
  settingFitsScope,
} from '../../../lib/promotion-offer'
import { type ChoiceCardOption, ChoiceCardPicker } from '../choice-card-picker'
import { FreeItemFields } from './free-item-fields'
import { actionFormSlot, newLocalId, type PromotionActionFormDraft } from './types'

const BUILT_IN_ACTIONS = [
  ...Object.values(SCOPE_ACTION_TYPES),
  'free_shipping',
  'create_line_items',
]

/** The calculators and actions the API offers, an extension's included. */
export function useOfferCatalog() {
  const order = usePromotionActionCalculators(SCOPE_ACTION_TYPES.order).data?.data ?? []
  const item = usePromotionActionCalculators(SCOPE_ACTION_TYPES.item).data?.data ?? []
  const actions = usePromotionActionTypes().data?.data ?? []
  return { calculators: { order, item }, actions } satisfies OfferCatalog
}

/** Whether an extension brings its own editor for an action type. */
export function useHasOwnEditor(actionType: string | undefined): boolean {
  return useSlotEntries(actionFormSlot(actionType ?? '')).length > 0
}

/**
 * Every discount a promotion can give, named and explained in one way. The
 * form and the sheet for a further discount both choose from it.
 */
export function DiscountPicker({
  action,
  onChange,
}: {
  action?: PromotionActionFormDraft
  onChange: (next: PromotionActionFormDraft) => void
}) {
  const { t } = useTranslation()
  const { defaultCurrency } = useStore()
  const catalog = useOfferCatalog()
  const [expanded, setExpanded] = useState(false)
  const offer = action && offerOf(action)

  const builtIn = (kind: (typeof COMMON_OFFER_KINDS | typeof MORE_OFFER_KINDS)[number]) => ({
    value: kind,
    label: t(`admin.promotions.offer_kinds.${kind}.label`),
    description: t(`admin.promotions.offer_kinds.${kind}.description`),
  })
  const calculators = new Map(
    [...catalog.calculators.order, ...catalog.calculators.item]
      .filter((calculator) => !isBuiltInCalculator(calculator.type))
      .map((calculator) => [normalizeCalculatorType(calculator.type), calculator]),
  )
  const common: ChoiceCardOption<OfferKind>[] = COMMON_OFFER_KINDS.map(builtIn)
  const more: ChoiceCardOption<OfferKind>[] = [
    ...MORE_OFFER_KINDS.map(builtIn),
    ...[...calculators].map(([type, calculator]) => ({
      value: `calculator:${type}` as const,
      label: typeLabel('calculator', type, calculator.label),
      description: typeDescription('calculator', type),
    })),
    ...catalog.actions
      .filter(({ type }) => !BUILT_IN_ACTIONS.includes(type))
      .map(({ type, label, description }) => ({
        value: `action:${type}` as const,
        label: typeLabel('promotion_action', type, label),
        description: typeDescription('promotion_action', type, description),
      })),
  ]
  const showsMore = expanded || more.some((option) => option.value === offer?.kind)

  return (
    <div className="flex flex-col items-start gap-2">
      <div className="w-full">
        <ChoiceCardPicker
          columns={2}
          options={showsMore ? [...common, ...more] : common}
          value={offer?.kind ?? null}
          onChange={(kind) =>
            onChange(
              actionForOffer(
                { kind, scope: offer?.scope },
                { current: action, currency: defaultCurrency, localId: newLocalId(), catalog },
              ),
            )
          }
        />
      </div>
      {!showsMore && (
        <Button type="button" variant="ghost" size="sm" onClick={() => setExpanded(true)}>
          {t('admin.promotions.actions_card.more_options')}
          <ChevronDownIcon className="size-4" />
        </Button>
      )}
    </div>
  )
}

/** The settings of the chosen discount: how much, which items, and what it applies to. */
export function DiscountSettings({
  action,
  error,
  idPrefix,
  onChange,
}: {
  action: PromotionActionFormDraft
  error?: { message?: string }
  /** Set where another of these forms can be open on the page. */
  idPrefix?: string
  onChange: (next: PromotionActionFormDraft) => void
}) {
  const { t } = useTranslation()
  const { defaultCurrency } = useStore()
  const catalog = useOfferCatalog()
  const offer = offerOf(action)

  if (offer.kind === 'free_item') {
    return (
      <FreeItemFields
        items={action.line_items ?? []}
        error={error}
        onChange={(line_items) => onChange({ ...action, line_items })}
      />
    )
  }

  const calculator = action.calculator
  const { scope } = offer
  if (!scope || !calculator) {
    const schema = catalog.actions.find((type) => type.type === action.type)?.schema
    if (!Object.keys(schema?.properties ?? {}).length) return null
    return (
      <PreferencesForm
        key={action.type}
        schema={schema}
        idPrefix={idPrefix}
        values={action.preferences ?? {}}
        onChange={(preferences) => onChange({ ...action, preferences })}
      />
    )
  }

  const type = normalizeCalculatorType(calculator.type ?? '')
  const preferences = calculator.preferences ?? {}
  const fullSchema = catalog.calculators[scope].find(
    (entry) => normalizeCalculatorType(entry.type) === type,
  )?.schema
  // A setting that does not fit stays only where it is saved as on, to be turned off.
  const schema =
    fullSchema &&
    filterPreferenceSchema(
      fullSchema,
      (key) => settingFitsScope(key, type, scope) || preferences[key] === true,
    )
  const valueKey = offerValueKey(action)
  const scopes = scopesOf(offer.kind, catalog)

  function changeScope(next: Offer['scope']) {
    onChange(
      actionForOffer(
        { kind: offer.kind, scope: next },
        { current: action, currency: defaultCurrency, localId: newLocalId(), catalog },
      ),
    )
  }

  return (
    <FieldGroup>
      <PreferencesForm
        // The tier rows are kept by the form itself, so another discount starts afresh.
        key={`${action._localId}-${type}`}
        schema={schema}
        idPrefix={idPrefix}
        labelOverrides={{
          flat_percent: t('admin.preferences.percent'),
          first_item: t('admin.promotions.offer_card.first_item'),
          additional_item: t('admin.promotions.offer_card.additional_item'),
          max_items: t('admin.promotions.offer_card.max_items'),
        }}
        values={preferences}
        errors={valueKey ? { [valueKey]: error?.message } : undefined}
        reportBlank={valueKey ? [valueKey] : undefined}
        onChange={(next) =>
          onChange({ ...action, calculator: { ...calculator, preferences: next } })
        }
      />
      {scopes.length > 1 && (
        <ChoiceCardPicker
          label={t('admin.promotions.offer_card.applies_to')}
          columns={2}
          options={scopes.map((value) => ({
            value,
            label: t(`admin.promotions.offer_scopes.${value}.label`),
            description: t(`admin.promotions.offer_scopes.${value}.description`),
          }))}
          value={scope}
          onChange={changeScope}
        />
      )}
    </FieldGroup>
  )
}
