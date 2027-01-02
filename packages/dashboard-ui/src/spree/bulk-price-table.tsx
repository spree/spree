import { PlusIcon, XIcon } from 'lucide-react'
import { useMemo } from 'react'
import { Alert, AlertDescription } from '../ui/alert'
import { Button } from '../ui/button'
import { PageNav } from '../ui/pagination'
import {
  DataGrid,
  type DataGridColumn,
  DecimalCell,
  editableRowIndex,
  MoneyCell,
  ReadOnlyCell,
} from './data-grid'
import { CircleAlertIcon } from './icons'
import { SearchInput } from './search-input'

export interface BulkPriceRow {
  // Unique row id. For header rows use a synthetic key (e.g. `header:<groupId>`);
  // the table renders headers via `renderSectionHeader` without an editable cell.
  id: string
  // `tier` rows are a variant's quantity breaks. They are editable rows like
  // any other, so Tab and the arrow keys flow through them rather than
  // stopping at the variant. The last one is always blank and waiting — a
  // ladder is grown by typing in it, not by asking for a row first
  // (docs/plans/6.0-volume-pricing.md).
  kind: 'header' | 'item' | 'tier'
  // Header rows: the section title (typically the product name).
  groupLabel?: string
  // Item rows.
  variantLabel?: string | null
  sku?: string | null
  // Display strings — the caller decides whether to ship the locale-formatted
  // user input or the API's canonical decimal. The table passes them through.
  amount?: string | null
  compareAt?: string | null
  // On a `tier` row: the quantity it applies from, as typed.
  minQuantity?: string
  // The trailing blank row a variant always carries. It commits to a real
  // break the moment it holds a quantity and a price.
  blank?: boolean
}

export interface BulkPriceTableLabels {
  /** Column header for the variant label column. */
  variant: string
  /** Column header for the SKU column. */
  sku: string
  /** Column header for the amount column. */
  price: string
  /** Column header for the compare-at-amount column. */
  compareAt: string
  /** Placeholder for a variant row with no options text (e.g. "Default"). */
  variantDefault: string
  /** Placeholder text for the search input. Omit to hide the search input. */
  searchPlaceholder?: string
  /** Accessible name for the search field's clear button. */
  clearSearch?: string
  /** A short message shown above the grid summarising the matching row count. */
  countSummary?: string
  /** Shown when the loading flag is set. */
  loading: string
  /** @deprecated The page numbers carry their own labels. Removed in 6.5. */
  pageOf?: string
  /** @deprecated The page numbers carry their own labels. Removed in 6.5. */
  prev?: string
  /** @deprecated The page numbers carry their own labels. Removed in 6.5. */
  next?: string
  /** Shown when not loading and rows.length === 0 and no search query. */
  emptyMessage?: string
  /** Shown when not loading and rows.length === 0 and a search query is set. */
  emptySearchMessage?: string
  /** Aria label on the DataGrid for screen readers. */
  gridAriaLabel?: string
  /** Aria-label template for the amount input. `{label}` is replaced with the variant label. */
  priceAriaTemplate?: string
  /** Aria-label template for the compare-at input. `{label}` is replaced with the variant label. */
  compareAtAriaTemplate?: string
  /** Column header over the quantity column. Omit to hide the column. */
  tierFrom?: string
  /** The "add a break" row's label. */
  tierAdd?: string
  /** Accessible name for a tier row's remove button. */
  tierRemove?: string
  /** Accessible name for a tier row's quantity input. */
  tierQuantity?: string
}

export interface BulkPriceTableProps {
  rows: BulkPriceRow[]
  /** Currency symbol shown inside the money cells (e.g. "$", "€"). */
  symbol: string
  /** Decimal separator used by the cell formatter (e.g. "." or ","). */
  decimal: string
  /** Localized strings — the caller owns translations. */
  labels: BulkPriceTableLabels
  /** Called when the user commits a value to a cell. The id is the row id. */
  onChange: (rowId: string, field: 'amount' | 'compareAt', value: string | null) => void
  /** Edits a tier row's quantity. */
  onTierQuantityChange?: (rowId: string, value: string) => void
  /** Appends a break to the variant the `tier-add` row belongs to. */
  onTierAdd?: (rowId: string) => void
  /** Removes a tier row. */
  onTierRemove?: (rowId: string) => void
  /** Why the last save was refused. Rendered above the grid rather than
   *  toasted: this table lives in a dialog, and the toast viewport sits
   *  below the overlay layer so nothing raised from in here is visible. */
  error?: string | null

  // Optional state for the toolbar + pagination footer. Omitting all of these
  // hides the toolbar/pagination entirely (use for in-memory single-page lists).
  search?: string
  onSearchChange?: (next: string) => void
  page?: number
  totalPages?: number
  onPageChange?: (next: number) => void
  isLoading?: boolean
}

/**
 * Presentational primitive for any "spreadsheet of variant prices" UI. Owns
 * the DataGrid columns, money-cell wiring, currency-aware formatting, search
 * input, and pagination footer. Owns NO data fetching, edit tracking, or save
 * logic — the caller projects its rows into BulkPriceRow shape and writes
 * edits back through `onChange`.
 */
export function BulkPriceTable({
  rows,
  symbol,
  decimal,
  labels,
  onChange,
  onTierQuantityChange,
  onTierAdd,
  onTierRemove,
  search,
  onSearchChange,
  page,
  totalPages,
  onPageChange,
  isLoading,
  error,
}: BulkPriceTableProps) {
  const columns = useMemo<DataGridColumn<BulkPriceRow>[]>(
    () => [
      {
        id: 'variant',
        header: labels.variant,
        cell: ({ row }) => {
          const r = row.original

          // A break belongs to the variant above it, so it says nothing here
          // — the indent and the quantity column carry the relationship.
          if (r.kind === 'tier') return null

          if (r.kind !== 'item') return null
          return (
            <ReadOnlyCell className="text-muted-foreground sm:w-max sm:max-w-64">
              {r.variantLabel ?? labels.variantDefault}
            </ReadOnlyCell>
          )
        },
      },
      {
        id: 'sku',
        header: labels.sku,
        cell: ({ row }) => {
          const r = row.original
          if (r.kind !== 'item') return null
          return (
            <ReadOnlyCell className="font-mono text-xs text-muted-foreground sm:w-max sm:max-w-48">
              {r.sku ?? '—'}
            </ReadOnlyCell>
          )
        },
      },
      // The quantity a row's price applies from. A variant's own price is the
      // ladder's first rung and always reads 1 — which is why this is a
      // column rather than a panel: every price in the sheet has a quantity,
      // and only the breaks have one worth typing
      // (docs/plans/6.0-volume-pricing.md).
      ...(labels.tierFrom
        ? [
            {
              id: 'min_quantity',
              header: () => <span className="block text-right">{labels.tierFrom}</span>,
              cell: ({ row, table }) => {
                const r = row.original
                if (r.kind === 'item') {
                  // justify-end, not text-right: ReadOnlyCell is a flex row,
                  // so the quantity would otherwise sit left of every editable
                  // quantity below it.
                  return (
                    <ReadOnlyCell className="justify-end text-muted-foreground tabular-nums">
                      1
                    </ReadOnlyCell>
                  )
                }

                if (r.kind !== 'tier') return null

                const coords = { row: editableRowIndex(table.getRowModel().rows, r.id), col: 2 }
                return (
                  // Decimal rather than number: a rung being typed has no
                  // quantity yet, and a numeric cell would show that as 0 —
                  // a value nobody chose and the server refuses.
                  <DecimalCell
                    coords={coords}
                    value={r.minQuantity || null}
                    onChange={(next) => onTierQuantityChange?.(r.id, next ?? '')}
                    decimal={decimal}
                    ariaLabel={labels.tierQuantity ?? labels.tierFrom ?? ''}
                  />
                )
              },
            } satisfies DataGridColumn<BulkPriceRow>,
          ]
        : []),
      {
        id: 'amount',
        header: () => <span className="block text-right">{labels.price}</span>,
        cell: ({ row, table }) => {
          const r = row.original
          // A break's unit price sits in the price column, under the price it
          // replaces from that quantity up.
          if (r.kind !== 'item' && r.kind !== 'tier') return null
          const coords = { row: editableRowIndex(table.getRowModel().rows, row.id), col: 3 }
          const label =
            r.kind === 'tier'
              ? `${labels.tierFrom ?? ''} ${r.minQuantity ?? ''}`.trim()
              : (r.variantLabel ?? labels.variantDefault)
          return (
            <MoneyCell
              coords={coords}
              value={r.amount ?? null}
              onChange={(next) => onChange(r.id, 'amount', next)}
              symbol={symbol}
              decimal={decimal}
              ariaLabel={labels.priceAriaTemplate?.replace('{label}', label) ?? label}
            />
          )
        },
      },
      {
        id: 'compare_at',
        header: () => <span className="block text-right">{labels.compareAt}</span>,
        cell: ({ row, table }) => {
          const r = row.original
          // Variants only: a break is a contracted unit price, never a claim
          // about a former one.
          if (r.kind !== 'item') return null
          const coords = { row: editableRowIndex(table.getRowModel().rows, row.id), col: 4 }
          const label = r.variantLabel ?? labels.variantDefault
          return (
            <MoneyCell
              coords={coords}
              value={r.compareAt ?? null}
              onChange={(next) => onChange(r.id, 'compareAt', next)}
              symbol={symbol}
              decimal={decimal}
              ariaLabel={labels.compareAtAriaTemplate?.replace('{label}', label) ?? label}
            />
          )
        },
      },
      // A break removes itself where it sits; the trailing blank row offers
      // the plus that starts another. Both fill the cell, so the whole square
      // is the target rather than a small glyph inside it.
      ...(onTierRemove
        ? [
            {
              id: 'tier_actions',
              header: () => <span className="sr-only">{labels.tierRemove}</span>,
              cell: ({ row }) => {
                const r = row.original
                if (r.kind !== 'tier') return null

                if (r.blank) {
                  return (
                    <Button
                      type="button"
                      variant="ghost"
                      aria-label={labels.tierAdd}
                      className="size-full min-h-9 rounded-none text-muted-foreground"
                      onClick={() => onTierAdd?.(r.id)}
                    >
                      <PlusIcon className="size-4" />
                    </Button>
                  )
                }

                return (
                  <Button
                    type="button"
                    variant="destructive-ghost"
                    aria-label={labels.tierRemove}
                    className="size-full min-h-9 rounded-none text-muted-foreground"
                    onClick={() => onTierRemove(r.id)}
                  >
                    <XIcon className="size-4" />
                  </Button>
                )
              },
            } satisfies DataGridColumn<BulkPriceRow>,
          ]
        : []),
    ],
    [symbol, decimal, onChange, onTierQuantityChange, onTierAdd, onTierRemove, labels],
  )

  const showToolbar =
    labels.countSummary !== undefined ||
    (onSearchChange !== undefined && labels.searchPlaceholder !== undefined)
  const showPagination =
    page !== undefined && totalPages !== undefined && totalPages > 1 && onPageChange !== undefined
  const isEmpty = !isLoading && rows.length === 0
  const hasSearch = !!search && search.length > 0

  // Searching or paging means the table fills a dialog, so it scrolls between
  // the two bars. Without them it scrolls with the page it sits on.
  const scrollable = showToolbar || showPagination

  return (
    // Padding lives on the toolbar and the pager, not on this wrapper: the
    // grid between them should run to the container's edges, the way a
    // table in a card does.
    <div className="flex h-full flex-col">
      {error && (
        <Alert variant="destructive" className="mx-5 my-3 w-auto shrink-0">
          <CircleAlertIcon />
          <AlertDescription>{error}</AlertDescription>
        </Alert>
      )}
      {showToolbar && (
        // Always-mounted toolbar. Conditionally rendering the search input
        // would unmount it whenever a deferred query refetches into the
        // loading state, blurring the field mid-keystroke.
        <div className="flex shrink-0 items-center justify-between gap-3 px-5 py-3">
          {labels.countSummary !== undefined && (
            <p className="text-base text-muted-foreground">{labels.countSummary}</p>
          )}
          {onSearchChange !== undefined && labels.searchPlaceholder !== undefined && (
            <SearchInput
              placeholder={labels.searchPlaceholder}
              value={search ?? ''}
              onValueChange={onSearchChange}
              clearLabel={labels.clearSearch}
              className="ms-auto h-9 max-w-sm"
            />
          )}
        </div>
      )}

      {/* No `overflow-auto` here: the grid inside owns its own scroller
          (it needs one for the sticky header), and a second one around it
          nests two scrollbars over the same content. */}
      <div className="min-h-0 flex-1">
        {isLoading ? (
          <p className="p-5 text-base text-muted-foreground">{labels.loading}</p>
        ) : isEmpty ? (
          <p className="p-5 text-base text-muted-foreground">
            {hasSearch
              ? (labels.emptySearchMessage ?? labels.emptyMessage ?? '')
              : (labels.emptyMessage ?? '')}
          </p>
        ) : (
          <DataGrid<BulkPriceRow>
            rows={rows}
            columns={columns}
            getRowId={(row) => row.id}
            renderSectionHeader={(row) =>
              row.kind === 'header' ? (
                <div className="truncate font-medium">{row.groupLabel}</div>
              ) : null
            }
            aria-label={labels.gridAriaLabel}
            scrollable={scrollable}
            // Closes a table that ends above the bottom of the dialog.
            // On a page it has no scroller, so a phone gives the SKU's room to the prices.
            className={
              scrollable
                ? 'min-w-[56rem] [&_tbody_tr:last-child>*]:border-b'
                : 'max-sm:[&_tr>*:nth-child(2)]:hidden'
            }
          />
        )}
      </div>

      {showPagination && (
        <div className="@container flex shrink-0 justify-end border-t border-border-subtle px-5 py-3 text-base text-muted-foreground tabular-nums">
          <PageNav
            page={page}
            pages={totalPages}
            onPageChange={onPageChange}
            disabled={isLoading}
          />
        </div>
      )}
    </div>
  )
}
