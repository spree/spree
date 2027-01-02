import type { PreferenceSchema } from '@spree/admin-sdk'
import { defaultPreferences } from '@spree/dashboard-core'
import type { PromotionActionFormDraft } from '../components/spree/promotion-editors/types'
import { normalizeCalculatorType } from './promotion-calculator-type'

/** The offers the promotion form always shows. */
export const COMMON_OFFER_KINDS = ['percent', 'amount', 'free_shipping', 'free_item'] as const
/** The rest of the built-in offers, shown on request. */
export const MORE_OFFER_KINDS = ['tiered_percent', 'tiered_amount', 'by_quantity'] as const
export type BuiltInOfferKind =
  | (typeof COMMON_OFFER_KINDS)[number]
  | (typeof MORE_OFFER_KINDS)[number]

/** What a discount is taken off. */
export const OFFER_SCOPES = ['order', 'item'] as const
export type OfferScope = (typeof OFFER_SCOPES)[number]

export const SCOPE_ACTION_TYPES: Record<OfferScope, string> = {
  order: 'create_adjustment',
  item: 'create_item_adjustments',
}

/**
 * What a promotion action gives the customer. An extension's own calculator
 * is `calculator:<type>`, and its own action `action:<type>`.
 */
export type OfferKind = BuiltInOfferKind | `calculator:${string}` | `action:${string}`

export interface Offer {
  kind: OfferKind
  scope?: OfferScope
}

const DISCOUNTS: readonly {
  kind: BuiltInOfferKind
  scope: OfferScope
  calculator: string
  /** The setting a merchant has to fill in. */
  value?: string
}[] = [
  { kind: 'percent', scope: 'order', calculator: 'flat_percent_item_total', value: 'flat_percent' },
  { kind: 'percent', scope: 'item', calculator: 'percent_on_line_item', value: 'percent' },
  { kind: 'amount', scope: 'order', calculator: 'flat_rate', value: 'amount' },
  { kind: 'amount', scope: 'item', calculator: 'flat_rate', value: 'amount' },
  { kind: 'tiered_percent', scope: 'order', calculator: 'tiered_percent' },
  { kind: 'tiered_amount', scope: 'order', calculator: 'tiered_flat_rate' },
  { kind: 'by_quantity', scope: 'order', calculator: 'flexi_rate' },
  { kind: 'by_quantity', scope: 'item', calculator: 'flexi_rate' },
]

/** Whether a calculator is behind one of the built-in offers. */
export function isBuiltInCalculator(type: string): boolean {
  return DISCOUNTS.some((row) => row.calculator === normalizeCalculatorType(type))
}

/** Whether an item is on sale is asked of one item, so the whole order cannot be limited by it. */
const ITEM_ONLY_SETTING = 'apply_only_on_full_priced_items'

/** Whether a setting of a calculator makes sense for what the discount is taken off. */
export function settingFitsScope(key: string, calculator: string, scope: OfferScope): boolean {
  return scope === 'item' || key !== ITEM_ONLY_SETTING || !isBuiltInCalculator(calculator)
}

function scopeOf(action: PromotionActionFormDraft): OfferScope | undefined {
  return OFFER_SCOPES.find((scope) => SCOPE_ACTION_TYPES[scope] === action.type)
}

function discountOf(action: PromotionActionFormDraft) {
  const scope = scopeOf(action)
  const calculator = normalizeCalculatorType(action.calculator?.type ?? '')
  return DISCOUNTS.find((row) => row.scope === scope && row.calculator === calculator)
}

/** The offer an action makes. */
export function offerOf(action: PromotionActionFormDraft): Offer {
  if (action.type === 'free_shipping') return { kind: 'free_shipping' }
  if (action.type === 'create_line_items') return { kind: 'free_item' }

  const discount = discountOf(action)
  if (discount) return { kind: discount.kind, scope: discount.scope }

  const scope = scopeOf(action)
  if (scope && action.calculator?.type) {
    return { kind: `calculator:${normalizeCalculatorType(action.calculator.type)}`, scope }
  }
  return { kind: `action:${action.type}` }
}

/** The setting that holds the percentage or amount an action takes off. */
export function offerValueKey(action: PromotionActionFormDraft): string | undefined {
  return discountOf(action)?.value
}

/** The percentage or amount an action takes off, as typed. */
export function offerValue(action: PromotionActionFormDraft): string {
  const key = offerValueKey(action)
  const value = key && action.calculator?.preferences?.[key]
  return value === null || value === undefined ? '' : String(value)
}

/** What is still to be entered before an action gives the customer anything. */
export function missingFromOffer(action: PromotionActionFormDraft): 'value' | 'items' | null {
  if (offerValueKey(action) && offerValue(action) === '') return 'value'
  if (action.type === 'create_line_items' && !action.line_items?.length) return 'items'
  return null
}

/** The settings each calculator and action takes, from the API's catalogs. */
export interface OfferCatalog {
  calculators: Record<
    OfferScope,
    readonly { type: string; label?: string; schema: PreferenceSchema }[]
  >
  actions: readonly { type: string; schema: PreferenceSchema }[]
}

/** The scopes an offer can be taken off, in the order the form lists them. */
export function scopesOf(kind: OfferKind, catalog?: OfferCatalog): OfferScope[] {
  if (kind.startsWith('calculator:')) {
    const type = kind.slice('calculator:'.length)
    return OFFER_SCOPES.filter((scope) =>
      catalog?.calculators[scope].some((row) => normalizeCalculatorType(row.type) === type),
    )
  }
  return DISCOUNTS.filter((row) => row.kind === kind).map((row) => row.scope)
}

/**
 * The action that makes an offer. A change within the same action type keeps
 * the saved row; another type is a new row, which replaces the old one on save.
 */
export function actionForOffer(
  offer: Offer,
  {
    current,
    currency,
    localId,
    catalog,
  }: {
    current?: PromotionActionFormDraft
    currency: string
    localId: string
    catalog?: OfferCatalog
  },
): PromotionActionFormDraft {
  const row = (type: string): PromotionActionFormDraft => {
    if (current?.type === type) {
      return { _localId: current._localId, id: current.id, type, preferences: current.preferences }
    }
    const schema = catalog?.actions.find((action) => action.type === type)?.schema
    return { _localId: localId, type, preferences: defaultPreferences(schema, { currency }) }
  }

  if (offer.kind === 'free_shipping') return row('free_shipping')
  if (offer.kind === 'free_item') return row('create_line_items')
  if (offer.kind.startsWith('action:')) return row(offer.kind.slice('action:'.length))

  const scopes = scopesOf(offer.kind, catalog)
  const scope = offer.scope && scopes.includes(offer.scope) ? offer.scope : (scopes[0] ?? 'order')
  const discount = DISCOUNTS.find((entry) => entry.kind === offer.kind && entry.scope === scope)
  const type = discount?.calculator ?? offer.kind.slice('calculator:'.length)

  return {
    ...row(SCOPE_ACTION_TYPES[scope]),
    calculator: { type, preferences: preferencesFor() },
  }

  function preferencesFor(): Record<string, unknown> {
    // What was entered for the same kind survives a change of what it applies to.
    const kept = current && offerOf(current).kind === offer.kind ? current : undefined
    if (kept && normalizeCalculatorType(kept.calculator?.type ?? '') === type) {
      return forScope(kept.calculator?.preferences ?? {})
    }
    if (discount?.value) {
      return {
        [discount.value]: kept ? offerValue(kept) : '',
        ...(offer.kind === 'amount' ? { currency } : {}),
      }
    }
    const schema = catalog?.calculators[scope].find(
      (entry) => normalizeCalculatorType(entry.type) === type,
    )?.schema
    return forScope(defaultPreferences(schema, { currency }))
  }

  function forScope(preferences: Record<string, unknown>): Record<string, unknown> {
    return Object.fromEntries(
      Object.entries(preferences).filter(([key]) => settingFitsScope(key, type, scope)),
    )
  }
}
