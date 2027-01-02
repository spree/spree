import { DimensionUnit, isMoneyInput, normalizeMoneyInput, WeightUnit } from '@spree/core'
import type { ProductFormValues, VariantFormValues } from '@spree/dashboard-core'
import { useCountries, useCountryDisplayName } from '@spree/dashboard-core'
import {
  type BulkVariantsChange,
  type BulkVariantsRow,
  BulkVariantsTable,
  Button,
  Dialog,
  DialogBody,
  DialogContent,
  DialogHeader,
  DialogTitle,
} from '@spree/dashboard-ui'
import { useCallback, useEffect, useMemo, useRef } from 'react'
import { type UseFormReturn, useWatch } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { useMoneyLocale } from '../hooks/use-money-locale'
import { cartonSize } from './carton-size'
import { normalizeCustomsDescription, normalizeHsCode } from './normalize-customs'
import { UNIT_COST } from './product-schema'
import {
  useFormCartonPackageTypes as useCartonPackageTypes,
  useFormOptionTypes as useOptionTypes,
  useFormTaxCategories as useTaxCategories,
} from './use-product-form-data'
import { decimalMark, restoreVariantRow } from './variant-edit-sheet'
import { composeOptionsText } from './variants-matrix'

interface Props {
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  form: UseFormReturn<ProductFormValues, any, any>
  open: boolean
  onOpenChange: (open: boolean) => void
  /** A product save is in flight: the editor's controls are held until it settles. */
  readOnly?: boolean
}

/**
 * Full-page bulk variant editor: a spreadsheet of every per-variant field
 * from the variant edit sheet (SKU, barcode, cost, shipping measurements + units,
 * availability, tax category) across all of a product's variants at once.
 * Selection, copy/paste, and drag-fill come from the shared DataGrid.
 *
 * Form-backed like the edit sheet: cells read from and write to the parent
 * product form's `variants[]`, so Done keeps the edits in form state (the
 * product Save button commits them) and Cancel restores the snapshot taken
 * when the dialog opened. Closing via Esc/overlay/X cancels, mirroring the
 * sheet.
 */
export function BulkVariantsDialog({ form, open, onOpenChange, readOnly = false }: Props) {
  const { t } = useTranslation()
  const variants = useWatch({ control: form.control, name: 'variants' }) ?? []
  const { data: optionTypesData } = useOptionTypes()
  const optionTypes = useMemo(() => optionTypesData?.data ?? [], [optionTypesData])
  const moneyLocale = useMoneyLocale()
  const costDecimal = decimalMark(moneyLocale)
  const { data: taxCategoriesResponse } = useTaxCategories()
  const taxCategories = taxCategoriesResponse?.data ?? []
  const { data: cartonTypesResponse } = useCartonPackageTypes()
  const cartonTypes = cartonTypesResponse?.data ?? []
  const { countries } = useCountries()
  const countryName = useCountryDisplayName()

  // ISO codes as values — customs data must survive the countries table, and
  // a country record id would not.
  const countryOptions = useMemo(
    () =>
      countries.map((country) => ({
        value: country.iso,
        label: countryName(country),
      })),
    [countries, countryName],
  )

  // Snapshot the variants when the dialog opens so Cancel can restore them.
  // Deep-clone — `form.getValues` returns references into RHF's internal
  // state, and cell edits mutate them in place (same trap the edit sheet
  // documents).
  const snapshotRef = useRef<VariantFormValues[] | null>(null)
  useEffect(() => {
    if (!open) return
    snapshotRef.current = structuredClone(form.getValues('variants') ?? []) as VariantFormValues[]
  }, [open, form])

  const handleCancel = useCallback(() => {
    if (readOnly) return
    const snapshot = snapshotRef.current
    if (snapshot) {
      // The bulk editor never adds or removes rows, so indices are stable.
      snapshot.forEach((value, index) => {
        restoreVariantRow(form, index, value)
      })
    }
    snapshotRef.current = null
    onOpenChange(false)
  }, [form, onOpenChange, readOnly])

  const handleDone = useCallback(() => {
    snapshotRef.current = null
    onOpenChange(false)
  }, [onOpenChange])

  const rows = useMemo<BulkVariantsRow[]>(
    () =>
      variants.map((v, idx) => ({
        id: `variant:${idx}`,
        variantLabel: v.options.length > 0 ? composeOptionsText(v.options, optionTypes) : null,
        sku: v.sku ?? null,
        barcode: v.barcode ?? null,
        costPrice: v.cost_price ? v.cost_price.replace('.', costDecimal) : null,
        weight: v.weight != null ? String(v.weight) : null,
        weightUnit: v.weight_unit ?? null,
        height: v.height != null ? String(v.height) : null,
        width: v.width != null ? String(v.width) : null,
        depth: v.depth != null ? String(v.depth) : null,
        dimensionsUnit: v.dimensions_unit ?? null,
        preorderable: !!v.preorderable,
        backorderLimit: v.backorder_limit != null ? String(v.backorder_limit) : null,
        taxCategoryId: v.tax_category_id ?? null,
        hsCode: v.hs_code ?? null,
        countryOfOrigin: v.country_of_origin ?? null,
        customsDescription: v.customs_description ?? null,
        unitsPerCarton: v.units_per_carton ?? null,
        cartonPackageTypeId: v.carton_package_type_id ?? null,
        cartonWeight: v.carton_weight != null ? String(v.carton_weight) : null,
        cartonsPerPallet: v.cartons_per_pallet != null ? String(v.cartons_per_pallet) : null,
      })),
    [variants, optionTypes, costDecimal],
  )

  const handleChange = useCallback(
    (rowId: string, change: BulkVariantsChange) => {
      if (readOnly || !rowId.startsWith('variant:')) return
      const idx = Number.parseInt(rowId.slice('variant:'.length), 10)
      if (Number.isNaN(idx)) return
      const set = (path: Parameters<typeof form.setValue>[0], value: unknown) =>
        form.setValue(path, value as never, { shouldDirty: true })

      switch (change.field) {
        case 'sku':
          set(`variants.${idx}.sku`, change.value)
          break
        case 'barcode':
          set(`variants.${idx}.barcode`, change.value)
          break
        case 'costPrice': {
          // Shown and read in the admin's own number format, and kept as a
          // canonical string: a cost is money, never a float. Like the other
          // cells, one that is not a usable cost keeps its value.
          const typed = change.value?.trim() ?? ''
          if (typed === '') set(`variants.${idx}.cost_price`, null)
          else if (isMoneyInput(typed, moneyLocale)) {
            const canonical = normalizeMoneyInput(typed, moneyLocale)
            if (UNIT_COST.test(canonical)) set(`variants.${idx}.cost_price`, canonical)
          }
          break
        }
        case 'weightUnit':
          set(`variants.${idx}.weight_unit`, change.value)
          break
        case 'dimensionsUnit':
          set(`variants.${idx}.dimensions_unit`, change.value)
          break
        case 'taxCategoryId':
          set(`variants.${idx}.tax_category_id`, change.value)
          break
        case 'hsCode':
          set(`variants.${idx}.hs_code`, normalizeHsCode(change.value))
          break
        case 'countryOfOrigin':
          // Already an ISO code — SelectCell resolves pasted country names
          // against the option list before committing.
          set(`variants.${idx}.country_of_origin`, change.value)
          break
        case 'customsDescription':
          set(`variants.${idx}.customs_description`, normalizeCustomsDescription(change.value))
          break
        case 'cartonPackageTypeId':
          set(`variants.${idx}.carton_package_type_id`, change.value)
          break
        // Counts are held as typed strings so an unusable entry can be
        // reported rather than silently coerced away.
        case 'unitsPerCarton':
          set(`variants.${idx}.units_per_carton`, change.value)
          break
        case 'cartonsPerPallet':
          set(`variants.${idx}.cartons_per_pallet`, change.value)
          break
        case 'cartonWeight': {
          const parsed = readMeasure(change.value)
          if (parsed !== undefined) set(`variants.${idx}.carton_weight`, parsed)
          break
        }
        case 'preorderable':
          set(`variants.${idx}.preorderable`, change.value)
          break
        case 'backorderLimit': {
          const parsed = readMeasure(change.value)
          if (parsed !== undefined) {
            set(`variants.${idx}.backorder_limit`, parsed === null ? null : Math.trunc(parsed))
          }
          break
        }
        default: {
          // weight / height / width / depth
          const parsed = readMeasure(change.value)
          if (parsed !== undefined) set(`variants.${idx}.${change.field}`, parsed)
          break
        }
      }
    },
    [form, readOnly, moneyLocale],
  )

  const unitOptions = (units: readonly string[]) => units.map((u) => ({ value: u, label: u }))

  return (
    <Dialog open={open} onOpenChange={(next) => (next ? onOpenChange(true) : handleCancel())} modal>
      <DialogContent fullScreen showCloseButton={false}>
        <DialogHeader className="flex flex-row items-center justify-between gap-3 space-y-0 border-b p-3">
          <DialogTitle className="truncate">
            {t('admin.products.variants.bulk_edit.title')}
          </DialogTitle>
          <div className="flex items-center gap-2">
            <Button
              type="button"
              size="sm"
              variant="outline"
              disabled={readOnly}
              onClick={handleCancel}
            >
              {t('admin.actions.cancel')}
            </Button>
            <Button type="button" size="sm" disabled={readOnly} onClick={handleDone}>
              {t('admin.actions.done')}
            </Button>
          </div>
        </DialogHeader>
        {/* No gutter: the body holds nothing but the grid, so padding only
            narrows the space the columns have to fit in and leaves the
            table's own border floating inside the dialog's.

            `DialogBody` already scrolls on y and bounds its own height, so
            the grid inside it has something to size against and stays the one
            element that scrolls sideways. Do not add an overflow utility
            here: the base class sets the `overflow-y` longhand, which a bare
            `overflow-hidden` does not override at equal specificity. */}
        {/* Portaled out of the Variants card, so it needs its own fieldset. */}
        <fieldset disabled={readOnly} className="contents">
          <DialogBody className="min-h-0 flex-1 p-0">
            <BulkVariantsTable
              rows={rows}
              onChange={handleChange}
              weightUnitOptions={unitOptions(Object.values(WeightUnit))}
              dimensionUnitOptions={unitOptions(Object.values(DimensionUnit))}
              taxCategoryOptions={
                taxCategories.length > 0
                  ? taxCategories.map((c) => ({ value: c.id, label: c.name }))
                  : undefined
              }
              countryOptions={countryOptions.length > 0 ? countryOptions : undefined}
              cartonOptions={
                cartonTypes.length > 0
                  ? cartonTypes.map((carton) => ({
                      value: carton.id,
                      // The name stays the label: a pasted column matches on it.
                      label: carton.name,
                      hint: cartonSize(carton) ?? undefined,
                    }))
                  : undefined
              }
              labels={{
                variant: t('admin.pages.products.price_lists.edit_prices.columns.variant'),
                sku: t('admin.fields.variant.sku.label'),
                barcode: t('admin.fields.variant.barcode.label'),
                costPrice: t('admin.fields.variant.cost_price.label'),
                weight: t('admin.fields.variant.weight.label'),
                weightUnit: t('admin.fields.variant.weight_unit.label'),
                height: t('admin.fields.variant.height.label'),
                width: t('admin.fields.variant.width.label'),
                depth: t('admin.fields.variant.depth.label'),
                dimensionsUnit: t('admin.fields.variant.dimensions_unit.label'),
                preorderable: t('admin.fields.variant.preorderable.label'),
                backorderLimit: t('admin.fields.variant.backorder_limit.label'),
                taxCategory: t('admin.fields.tax_category_id.label'),
                hsCode: t('admin.fields.variant.hs_code.label'),
                countryOfOrigin: t('admin.fields.variant.country_of_origin.label'),
                customsDescription: t('admin.fields.variant.customs_description.label'),
                unitsPerCarton: t('admin.fields.variant.units_per_carton.label'),
                cartonPackageType: t('admin.fields.variant.carton_package_type_id.label'),
                cartonWeight: t('admin.fields.variant.carton_weight.label'),
                cartonsPerPallet: t('admin.fields.variant.cartons_per_pallet.label'),
                variantDefault: t('admin.products.variants.default_variant'),
                unitDefault: t('admin.products.variants.bulk_edit.unset'),
                taxCategoryNone: t('admin.products.variants.sheet.tax_category_placeholder'),
                countryOfOriginNone: t('admin.products.variants.bulk_edit.unset'),
                cartonPackageTypeNone: t('admin.products.variants.bulk_edit.unset'),
                gridAriaLabel: t('admin.products.variants.bulk_edit.grid_aria'),
              }}
            />
          </DialogBody>
        </fieldset>
      </DialogContent>
    </Dialog>
  )
}

// Cells show numbers with a period, so they read back the same way, with
// comma grouping (`1,500`) or a lone decimal comma (`2,5`) also accepted.
const MEASURE_INPUT = /^(?:(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?|\d+,\d+)$/

/**
 * A measurement typed or pasted into a cell: `null` when cleared, `undefined`
 * when it is not a non-negative number, so the cell keeps its value rather
 * than being mangled.
 */
function readMeasure(value: string | null | undefined): number | null | undefined {
  const typed = value?.trim() ?? ''
  if (typed === '') return null
  if (!MEASURE_INPUT.test(typed)) return undefined
  return Number(normalizeMoneyInput(typed, 'en'))
}
