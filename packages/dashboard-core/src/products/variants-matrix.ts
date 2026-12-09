// Pure helpers for the variants matrix on the product page.
//
// The matrix lets a merchant pick option types + values and writes the
// resulting cartesian product as RHF form state. These helpers stay pure
// (no React) so they can evolve independently of the UI shell.

import type { VariantFormValues } from '@spree/dashboard-core'
import type { PanelOptionType as OptionType } from '../api-client'

export interface SelectedOptionValue {
  name: string
  label?: string
}

export interface SelectedOptionType {
  // OptionType prefixed_id — only used for picker UX (re-selecting the row).
  id: string
  // Canonical option name (e.g. "size"). What the API matches on.
  name: string
  // Display label for the option type (e.g. "Size").
  label: string
  position: number
  // Ordered list of selected option values for this type.
  values: SelectedOptionValue[]
}

/**
 * Which option row the builder should open on its own: the first one still
 * awaiting values that the merchant hasn't already dismissed. A product type
 * seeds exactly such rows, so this puts the values picker in front of them
 * without a click — while leaving them able to close it.
 *
 * @returns the row's index, or -1 when nothing should auto-expand.
 */
export function autoExpandIndex(
  selected: SelectedOptionType[],
  dismissedIds: ReadonlySet<string>,
): number {
  return selected.findIndex(
    (optionType) => optionType.values.length === 0 && !dismissedIds.has(optionType.id),
  )
}

export interface VariantCombination {
  options: { name: string; value: string }[]
}

export function cartesianProduct<T>(arrays: T[][]): T[][] {
  return arrays.reduce<T[][]>(
    (acc, arr) => acc.flatMap((combo) => arr.map((v) => [...combo, v])),
    [[]],
  )
}

// Build the cartesian product of selected option values, preserving the
// option-type order (matters for the label "Red / Small" vs "Small / Red"
// and for stable row identity across re-renders).
export function generateVariantCombinations(selected: SelectedOptionType[]): VariantCombination[] {
  const ordered = [...selected]
    .sort((a, b) => a.position - b.position)
    .filter((ot) => ot.values.length > 0)
  if (ordered.length === 0) return []

  const valueMatrix = ordered.map((ot) => ot.values.map((v) => v.name))
  return cartesianProduct(valueMatrix).map((combo) => ({
    options: combo.map((value, idx) => ({ name: ordered[idx].name, value })),
  }))
}

// Stable key for an options set, used to match existing variants against
// newly-generated combinations. Sorted by name so order of insertion can't
// affect equality.
export function optionsKey(options: { name: string; value: string }[]): string {
  return [...options]
    .sort((a, b) => a.name.localeCompare(b.name))
    .map((o) => `${o.name}=${o.value}`)
    .join('|')
}

export interface ReconcileResult {
  // Carries persisted id/sku/prices/stock_levels forward for matched combos,
  // and stamps new entries with defaults. Position is the array index.
  next: VariantFormValues[]
  // Variants that no longer match any generated combination but carry
  // merchant data (a persisted id, typed SKU, prices, stock, weight, etc.).
  // They are left out of `next`, so a save removes them, and drive the
  // "N variants no longer match… will be removed on save" banner, where
  // "Keep all" puts them back.
  orphaned: VariantFormValues[]
}

// Match generated combinations against existing variants by options-set
// equality. Variants that no longer match are returned in `orphaned` rather
// than `next`: what the form saves is exactly what the banner promises.
// Passing the pending orphans back in with the form's variants lets one match
// again when the merchant reselects its options.
//
// Blank variants ship with empty `prices` + `stock_levels`. The inventory
// grid renders editable rows for every (variant × location) and creates
// entries on first edit; the pricing editor does the same per currency.
// No pre-seeding here means the payload stays clean — only locations the
// merchant actually touched land in the PATCH.
export function reconcileVariants(
  existing: VariantFormValues[],
  combinations: VariantCombination[],
): ReconcileResult {
  const existingByKey = new Map<string, VariantFormValues>()
  existing.forEach((v) => {
    existingByKey.set(optionsKey(v.options), v)
  })

  const matchedKeys = new Set<string>()
  const next: VariantFormValues[] = combinations.map((combo, index) => {
    const key = optionsKey(combo.options)
    const match = existingByKey.get(key)
    if (match) {
      matchedKeys.add(key)
      return { ...match, options: combo.options, position: index }
    }
    return blankVariant(combo.options, index)
  })

  // Unsaved rows without merchant data, and an option-less persisted default
  // variant without any, are dropped silently: the new combinations replace
  // them and there is nothing to lose.
  const orphaned = existing.filter((v) => {
    if (matchedKeys.has(optionsKey(v.options))) return false
    return variantHasMerchantData(v) || (v.options.length > 0 && !!v.id)
  })

  return { next, orphaned }
}

/** The orphans still waiting on a save: those the form doesn't hold again. */
export function pendingOrphans(
  orphans: VariantFormValues[],
  formVariants: Pick<VariantFormValues, 'options'>[],
): VariantFormValues[] {
  const formKeys = new Set(formVariants.map((v) => optionsKey(v.options ?? [])))
  return orphans.filter((v) => !formKeys.has(optionsKey(v.options)))
}

/**
 * What a page reports when a save succeeds or the form is discarded: the
 * `performance.now()` time the save was submitted, or `Infinity` for a discard.
 * The removals queued before it are settled.
 */
export interface SettledVariants {
  before: number
}

/**
 * When each orphan was queued, keeping the time of one that was already
 * queued, so a later settle can tell which ones a save covered.
 */
export function orphanTimes(
  orphans: VariantFormValues[],
  previous: ReadonlyMap<string, number>,
  now: number,
): Map<string, number> {
  return new Map(
    orphans.map((v) => {
      const key = optionsKey(v.options)
      return [key, previous.get(key) ?? now]
    }),
  )
}

/** The queue times of the orphans still pending, forgetting the rest. */
export function pendingTimes(
  times: ReadonlyMap<string, number>,
  pending: Pick<VariantFormValues, 'options'>[],
): Map<string, number> {
  const keys = new Set(pending.map((v) => optionsKey(v.options)))
  return new Map([...times].filter(([key]) => keys.has(key)))
}

/**
 * The orphans a settle leaves pending: those queued after the save was
 * submitted, which it did not cover. A discard covers all of them.
 */
export function stillPending(
  orphans: VariantFormValues[],
  times: ReadonlyMap<string, number>,
  settled: SettledVariants,
): VariantFormValues[] {
  return orphans.filter((v) => (times.get(optionsKey(v.options)) ?? 0) >= settled.before)
}

/**
 * Applies a settle to the orphans and their queue times together, so a settled
 * orphan's time is forgotten and the same variant queued later starts afresh.
 */
export function settleOrphans(
  orphans: VariantFormValues[],
  times: ReadonlyMap<string, number>,
  settled: SettledVariants,
): { orphans: VariantFormValues[]; times: Map<string, number> } {
  const remaining = stillPending(orphans, times, settled)
  return { orphans: remaining, times: orphanTimes(remaining, times, 0) }
}

// Does this variant carry merchant data we'd lose if dropped?
//
// Server-propagated default variants come back with `weight: 0` (NOT NULL
// column with default) and zero-count stock_levels for every active location.
// Treat those zero/default sentinels as "no data" — only truthy fields
// count the row as carrying intent. Without this, every saved
// single-variant product would be treated as an orphan on upgrade and the
// natural simple→multi-variant flow surfaces a confusing banner.
//
// Shipping fields (weight, dimensions) count when *positive* — `weight: 0`
// is the server's NOT NULL default and the initial form snapshot also
// writes `weight: 0`, so treating it as data would re-trigger the
// false-positive banner for every untouched product. A positive value
// means the merchant typed something (likely via the VariantEditSheet
// shipping section).
function variantHasMerchantData(v: VariantFormValues): boolean {
  return (
    !!v.sku ||
    !!v.barcode ||
    (v.prices?.length ?? 0) > 0 ||
    (v.stock_levels?.some((s) => (s.count_on_hand ?? 0) > 0) ?? false) ||
    (v.weight ?? 0) > 0 ||
    (v.height ?? 0) > 0 ||
    (v.width ?? 0) > 0 ||
    (v.depth ?? 0) > 0
  )
}

export function blankVariant(
  options: { name: string; value: string }[],
  position: number,
): VariantFormValues {
  return {
    sku: null,
    barcode: null,
    position,
    options,
    weight: null,
    height: null,
    width: null,
    depth: null,
    weight_unit: null,
    dimensions_unit: null,
    track_inventory: true,
    tax_category_id: null,
    prices: [],
    stock_levels: [],
  }
}

// Mirrors backend `Spree::Variant#options_text`: "Color: Silver, Size: XS" or
// "Color: Silver, Size: XS, and Material: Steel". Sorts by option-type position
// (backend `option_values.sort_by(&:option_type.position)`) and joins with the
// same `to_sentence(words_connector: ', ', two_words_connector: ', ')` rules —
// `, ` between items and `, and ` before the last when there are 3+. Falls back
// to slugs when a label isn't in the registry (e.g. a value the merchant just
// created in this session) and to input order for types not in the registry.
export function composeOptionsText(
  options: { name: string; value: string }[],
  optionTypes: OptionType[],
): string {
  const parts = options
    .map((o, idx) => {
      const ot = optionTypes.find((x) => x.name === o.name)
      const typeLabel = ot?.label ?? o.name
      const valueLabel = ot?.option_values?.find((v) => v.name === o.value)?.label ?? o.value
      // Stable position: registry value when present, otherwise the input index
      // pushed above any registry value so unknown types trail in input order.
      const position = ot?.position ?? Number.MAX_SAFE_INTEGER - options.length + idx
      return { text: `${typeLabel}: ${valueLabel}`, position, idx }
    })
    .sort((a, b) => a.position - b.position || a.idx - b.idx)
    .map((p) => p.text)

  if (parts.length < 3) return parts.join(', ')
  return `${parts.slice(0, -1).join(', ')}, and ${parts[parts.length - 1]}`
}

export function variantDisplayLabel(
  variant: Pick<VariantFormValues, 'options' | 'sku'>,
  fallback: string,
  optionTypes: OptionType[],
): string {
  if (variant.options.length > 0) {
    return composeOptionsText(variant.options, optionTypes)
  }
  if (variant.sku) return variant.sku
  return fallback
}
