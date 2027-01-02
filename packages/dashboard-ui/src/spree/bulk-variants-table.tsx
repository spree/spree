import { useMemo } from 'react'
import { cn } from '../lib/utils'
import {
  DataGrid,
  type DataGridColumn,
  DecimalCell,
  ReadOnlyCell,
  SelectCell,
  SwitchCell,
  TextCell,
} from './data-grid'

export interface BulkVariantsRow {
  id: string
  variantLabel?: string | null
  sku?: string | null
  barcode?: string | null
  /** Canonical decimal string, in the variant's cost currency. */
  costPrice?: string | null
  // Display strings — decimal weight/dimension values, or null for unset.
  weight?: string | null
  weightUnit?: string | null
  height?: string | null
  width?: string | null
  depth?: string | null
  dimensionsUnit?: string | null
  preorderable?: boolean
  backorderLimit?: string | null
  taxCategoryId?: string | null
  hsCode?: string | null
  /** ISO 3166-1 alpha-2 code, never a country record id. */
  countryOfOrigin?: string | null
  customsDescription?: string | null
  unitsPerCarton?: string | null
  cartonPackageTypeId?: string | null
  cartonWeight?: string | null
  cartonsPerPallet?: string | null
}

export type BulkVariantsField =
  | 'sku'
  | 'barcode'
  | 'costPrice'
  | 'weight'
  | 'weightUnit'
  | 'height'
  | 'width'
  | 'depth'
  | 'dimensionsUnit'
  | 'preorderable'
  | 'backorderLimit'
  | 'taxCategoryId'
  | 'hsCode'
  | 'countryOfOrigin'
  | 'customsDescription'
  | 'unitsPerCarton'
  | 'cartonPackageTypeId'
  | 'cartonWeight'
  | 'cartonsPerPallet'

export type BulkVariantsChange =
  | { field: Exclude<BulkVariantsField, 'preorderable'>; value: string | null }
  | { field: 'preorderable'; value: boolean }

export interface BulkVariantsTableLabels {
  /** Column headers. */
  variant: string
  sku: string
  barcode: string
  costPrice: string
  weight: string
  weightUnit: string
  height: string
  width: string
  depth: string
  dimensionsUnit: string
  preorderable: string
  backorderLimit: string
  taxCategory: string
  hsCode: string
  countryOfOrigin: string
  customsDescription: string
  unitsPerCarton: string
  cartonPackageType: string
  cartonWeight: string
  cartonsPerPallet: string
  /** Placeholder for a variant row with no options text (e.g. "Default"). */
  variantDefault: string
  /** Shown in unit cells with no explicit value ("inherit the default"). */
  unitDefault: string
  /** Shown in the tax-category cell when none is set. */
  taxCategoryNone: string
  /** Shown in the country-of-origin cell when none is set. */
  countryOfOriginNone: string
  /** Shown in the carton cell when the variant is packed into none. */
  cartonPackageTypeNone: string
  /** Aria label on the DataGrid for screen readers. */
  gridAriaLabel?: string
}

export interface BulkVariantsTableProps {
  rows: BulkVariantsRow[]
  /** Localized strings — the caller owns translations. */
  labels: BulkVariantsTableLabels
  weightUnitOptions: ReadonlyArray<{ value: string; label: string }>
  dimensionUnitOptions: ReadonlyArray<{ value: string; label: string }>
  /** Omit to hide the tax-category column (no tax categories configured). */
  taxCategoryOptions?: ReadonlyArray<{ value: string; label: string }>
  /**
   * The store's cartons. Omit to hide the packing columns entirely. The
   * optional `hint` carries each carton's size, so two similarly named ones
   * are told apart without leaving the sheet.
   */
  cartonOptions?: ReadonlyArray<{ value: string; label: string; hint?: string }>
  /**
   * Countries as `{ value: ISO, label: name }`. Omit to hide the customs
   * columns entirely (e.g. the country list has not loaded yet). Values are
   * ISO codes so the stored data survives the countries table going away.
   */
  countryOptions?: ReadonlyArray<{ value: string; label: string }>
  /** Called when the user commits a value to a cell. The id is the row id. */
  onChange: (rowId: string, change: BulkVariantsChange) => void
}

// Decimal columns in grid order, paired with their fixed keyboard column
// coordinate (see the coordinate map in the component body).
const DECIMAL_COLUMNS: ReadonlyArray<{
  field: 'weight' | 'height' | 'width' | 'depth'
  col: number
}> = [
  { field: 'weight', col: 4 },
  { field: 'height', col: 6 },
  { field: 'width', col: 7 },
  { field: 'depth', col: 8 },
]

/**
 * Presentational primitive for a "spreadsheet of variant fields" UI: SKU,
 * barcode, cost, shipping measurements + units, availability, tax category.
 * Selection, copy/paste, and drag-fill come from the DataGrid. Owns NO data
 * fetching, edit tracking, or save logic — the caller projects its rows into
 * BulkVariantsRow shape and writes edits back through `onChange`.
 */
export function BulkVariantsTable({
  rows,
  labels,
  weightUnitOptions,
  dimensionUnitOptions,
  taxCategoryOptions,
  countryOptions,
  cartonOptions,
  onChange,
}: BulkVariantsTableProps) {
  const columns = useMemo<DataGridColumn<BulkVariantsRow>[]>(() => {
    // Keyboard column coordinates, fixed per column: variant label is
    // read-only (unregistered), then sku=1, barcode=2, cost=3, weight=4,
    // unit=5, height=6, width=7, depth=8, unit=9, preorderable=10,
    // backorder=11, tax=12, hs code=13, origin=14, customs description=15,
    // carton=16, carton weight=17, cartons per pallet=18, units per carton=19.
    const numericHeader = (label: string) => () => <span className="block text-right">{label}</span>
    const rowLabel = (r: BulkVariantsRow) => r.variantLabel ?? labels.variantDefault

    const defs: DataGridColumn<BulkVariantsRow>[] = [
      {
        id: 'variant',
        header: labels.variant,
        cell: ({ row }) => (
          <ReadOnlyCell className="whitespace-nowrap text-muted-foreground">
            {rowLabel(row.original)}
          </ReadOnlyCell>
        ),
      },
      {
        id: 'sku',
        header: labels.sku,
        cell: ({ row }) => (
          <TextCell
            coords={{ row: row.index, col: 1 }}
            value={row.original.sku ?? null}
            onChange={(next) => onChange(row.original.id, { field: 'sku', value: next })}
            ariaLabel={`${labels.sku} — ${rowLabel(row.original)}`}
          />
        ),
      },
      {
        id: 'barcode',
        header: labels.barcode,
        cell: ({ row }) => (
          <TextCell
            coords={{ row: row.index, col: 2 }}
            value={row.original.barcode ?? null}
            onChange={(next) => onChange(row.original.id, { field: 'barcode', value: next })}
            ariaLabel={`${labels.barcode} — ${rowLabel(row.original)}`}
          />
        ),
      },
      {
        id: 'cost_price',
        header: numericHeader(labels.costPrice),
        cell: ({ row }) => (
          <DecimalCell
            coords={{ row: row.index, col: 3 }}
            value={row.original.costPrice ?? null}
            onChange={(next) => onChange(row.original.id, { field: 'costPrice', value: next })}
            ariaLabel={`${labels.costPrice} — ${rowLabel(row.original)}`}
          />
        ),
      },
      ...DECIMAL_COLUMNS.map<DataGridColumn<BulkVariantsRow>>(({ field, col }) => ({
        id: field,
        header: numericHeader(labels[field]),
        cell: ({ row }) => (
          <DecimalCell
            coords={{ row: row.index, col }}
            value={row.original[field] ?? null}
            onChange={(next) => onChange(row.original.id, { field, value: next })}
            ariaLabel={`${labels[field]} — ${rowLabel(row.original)}`}
          />
        ),
      })),
      {
        id: 'weight_unit',
        header: labels.weightUnit,
        cell: ({ row }) => (
          <SelectCell
            coords={{ row: row.index, col: 5 }}
            value={row.original.weightUnit ?? null}
            options={weightUnitOptions}
            nullLabel={labels.unitDefault}
            onChange={(next) => onChange(row.original.id, { field: 'weightUnit', value: next })}
            ariaLabel={`${labels.weightUnit} — ${rowLabel(row.original)}`}
          />
        ),
      },
      {
        id: 'dimensions_unit',
        header: labels.dimensionsUnit,
        cell: ({ row }) => (
          <SelectCell
            coords={{ row: row.index, col: 9 }}
            value={row.original.dimensionsUnit ?? null}
            options={dimensionUnitOptions}
            nullLabel={labels.unitDefault}
            onChange={(next) => onChange(row.original.id, { field: 'dimensionsUnit', value: next })}
            ariaLabel={`${labels.dimensionsUnit} — ${rowLabel(row.original)}`}
          />
        ),
      },
      {
        id: 'preorderable',
        header: labels.preorderable,
        cell: ({ row }) => (
          <SwitchCell
            coords={{ row: row.index, col: 10 }}
            value={row.original.preorderable ?? false}
            onChange={(next) => onChange(row.original.id, { field: 'preorderable', value: next })}
            ariaLabel={`${labels.preorderable} — ${rowLabel(row.original)}`}
          />
        ),
      },
      {
        id: 'backorder_limit',
        header: numericHeader(labels.backorderLimit),
        cell: ({ row }) => (
          <DecimalCell
            coords={{ row: row.index, col: 11 }}
            value={row.original.backorderLimit ?? null}
            onChange={(next) => onChange(row.original.id, { field: 'backorderLimit', value: next })}
            ariaLabel={`${labels.backorderLimit} — ${rowLabel(row.original)}`}
          />
        ),
      },
    ]

    if (taxCategoryOptions) {
      defs.push({
        id: 'tax_category',
        header: labels.taxCategory,
        cell: ({ row }) => (
          <SelectCell
            coords={{ row: row.index, col: 12 }}
            value={row.original.taxCategoryId ?? null}
            options={taxCategoryOptions}
            nullLabel={labels.taxCategoryNone}
            onChange={(next) => onChange(row.original.id, { field: 'taxCategoryId', value: next })}
            ariaLabel={`${labels.taxCategory} — ${rowLabel(row.original)}`}
          />
        ),
      })
    }

    // Customs columns travel together — classification is only meaningful
    // alongside the origin it is declared with.
    if (countryOptions) {
      defs.push(
        {
          id: 'hs_code',
          header: labels.hsCode,
          cell: ({ row }) => (
            <TextCell
              coords={{ row: row.index, col: 13 }}
              value={row.original.hsCode ?? null}
              onChange={(next) => onChange(row.original.id, { field: 'hsCode', value: next })}
              ariaLabel={`${labels.hsCode} — ${rowLabel(row.original)}`}
            />
          ),
        },
        {
          id: 'country_of_origin',
          header: labels.countryOfOrigin,
          cell: ({ row }) => (
            <SelectCell
              coords={{ row: row.index, col: 14 }}
              value={row.original.countryOfOrigin ?? null}
              options={countryOptions}
              nullLabel={labels.countryOfOriginNone}
              onChange={(next) =>
                onChange(row.original.id, { field: 'countryOfOrigin', value: next })
              }
              ariaLabel={`${labels.countryOfOrigin} — ${rowLabel(row.original)}`}
            />
          ),
        },
        {
          id: 'customs_description',
          header: labels.customsDescription,
          cell: ({ row }) => (
            <TextCell
              coords={{ row: row.index, col: 15 }}
              value={row.original.customsDescription ?? null}
              onChange={(next) =>
                onChange(row.original.id, { field: 'customsDescription', value: next })
              }
              ariaLabel={`${labels.customsDescription} — ${rowLabel(row.original)}`}
            />
          ),
        },
      )
    }

    // The packing chain travels together: a carton weight or a pallet count
    // means nothing without the carton they describe.
    if (cartonOptions) {
      defs.push(
        {
          id: 'units_per_carton',
          header: numericHeader(labels.unitsPerCarton),
          cell: ({ row }) => (
            <DecimalCell
              coords={{ row: row.index, col: 19 }}
              value={row.original.unitsPerCarton ?? null}
              onChange={(next) =>
                onChange(row.original.id, { field: 'unitsPerCarton', value: next })
              }
              ariaLabel={`${labels.unitsPerCarton} — ${rowLabel(row.original)}`}
            />
          ),
        },
        {
          id: 'carton_package_type',
          header: labels.cartonPackageType,
          cell: ({ row }) => (
            <SelectCell
              coords={{ row: row.index, col: 16 }}
              value={row.original.cartonPackageTypeId ?? null}
              options={cartonOptions}
              nullLabel={labels.cartonPackageTypeNone}
              onChange={(next) =>
                onChange(row.original.id, { field: 'cartonPackageTypeId', value: next })
              }
              ariaLabel={`${labels.cartonPackageType} — ${rowLabel(row.original)}`}
            />
          ),
        },
        {
          id: 'carton_weight',
          header: numericHeader(labels.cartonWeight),
          cell: ({ row }) => (
            <DecimalCell
              coords={{ row: row.index, col: 17 }}
              value={row.original.cartonWeight ?? null}
              onChange={(next) => onChange(row.original.id, { field: 'cartonWeight', value: next })}
              ariaLabel={`${labels.cartonWeight} — ${rowLabel(row.original)}`}
            />
          ),
        },
        {
          id: 'cartons_per_pallet',
          header: numericHeader(labels.cartonsPerPallet),
          cell: ({ row }) => (
            <DecimalCell
              coords={{ row: row.index, col: 18 }}
              value={row.original.cartonsPerPallet ?? null}
              onChange={(next) =>
                onChange(row.original.id, { field: 'cartonsPerPallet', value: next })
              }
              ariaLabel={`${labels.cartonsPerPallet} — ${rowLabel(row.original)}`}
            />
          ),
        },
      )
    }

    // Reorder to visual sequence: the coordinate map above is stable, but
    // the defs array built column groups out of order for concision.
    const order = [
      'variant',
      'sku',
      'barcode',
      'cost_price',
      'weight',
      'weight_unit',
      'height',
      'width',
      'depth',
      'dimensions_unit',
      'preorderable',
      'backorder_limit',
      'tax_category',
      'hs_code',
      'country_of_origin',
      'customs_description',
      'units_per_carton',
      'carton_package_type',
      'carton_weight',
      'cartons_per_pallet',
    ]
    return defs.sort((a, b) => order.indexOf(a.id as string) - order.indexOf(b.id as string))
  }, [
    onChange,
    labels,
    weightUnitOptions,
    dimensionUnitOptions,
    taxCategoryOptions,
    countryOptions,
    cartonOptions,
  ])

  // Roughly 130px a column, which is what the widest headers here ("Available
  // for pre-order", "Customs description") need before they wrap to two lines.
  // The grid scrolls sideways past that rather than squeezing them.
  const minWidth = cartonOptions
    ? 'min-w-[2600px]'
    : countryOptions
      ? 'min-w-[2080px]'
      : 'min-w-[1690px]'

  return (
    <DataGrid<BulkVariantsRow>
      rows={rows}
      columns={columns}
      getRowId={(row) => row.id}
      className={cn(minWidth, '[&_tbody_tr:last-child>*]:border-b')}
      aria-label={labels.gridAriaLabel}
      // Sets a min-width well past any viewport, so it has to scroll itself.
      scrollable
    />
  )
}
