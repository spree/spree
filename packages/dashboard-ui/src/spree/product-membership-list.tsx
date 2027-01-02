import {
  closestCenter,
  DndContext,
  type DragEndEvent,
  KeyboardSensor,
  PointerSensor,
  useSensor,
  useSensors,
} from '@dnd-kit/core'
import {
  arrayMove,
  SortableContext,
  sortableKeyboardCoordinates,
  useSortable,
  verticalListSortingStrategy,
} from '@dnd-kit/sortable'
import { CSS } from '@dnd-kit/utilities'
import { Fragment, type ReactElement, type ReactNode, useEffect, useMemo, useState } from 'react'
import { cn } from '../lib/utils'
import { Badge } from '../ui/badge'
import { Button } from '../ui/button'
import { Checkbox } from '../ui/checkbox'
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from '../ui/data-table'
import { Empty, EmptyHeader, EmptyMedia, EmptyTitle } from '../ui/empty'
import { Pagination, type PaginationMeta } from '../ui/pagination'
import { DragHandle } from './drag-handle'
import { PackageIcon, Undo2Icon, XIcon } from './icons'
import { ProductIdentity } from './product-identity'
import { SearchInput } from './search-input'

/** One product row in a membership list. */
/**
 * How many cells a sub-row must emit before and after the extra columns to
 * line up with the product rows above it. Reported by the list rather than
 * counted by the caller, since the leading cells depend on whether the list
 * is curatable and reorderable.
 */
export interface SubRowLayout {
  /** Cells before the product-name column (selection checkbox, drag handle). */
  leadingCells: number
  /** How many extra columns the caller's own `extraColumns` set contributes. */
  extraColumnCount: number
  /** Cells after the extra columns (the row-action column). */
  trailingCells: number
}

export interface ProductMembershipRow {
  id: string
  name?: string | null
  thumbnailUrl?: string | null
  /**
   * Deferred-editing state: `added` rows are staged locally and not yet
   * persisted (badged, not draggable); `removed` rows are struck through and
   * their remove button becomes a restore.
   */
  pending?: 'added' | 'removed'
  /**
   * A member the parent keeps by itself (a product a collection's rules
   * matched): no checkbox and no remove button.
   */
  locked?: boolean
}

/** All user-visible copy, so the component stays free of locale namespaces. */
export interface ProductMembershipListLabels {
  filterPlaceholder: string
  clearFilter: string
  noMatches: string
  empty: string
  loading: string
  columnProduct: string
  selectAll: string
  selectRow: string
  remove: string
  /** Required when any row can be `pending: 'removed'`. */
  restore?: string
  /** Badge on `pending: 'added'` rows. */
  pendingAddedBadge?: string
}

export interface ProductMembershipListProps {
  rows: ProductMembershipRow[]
  labels: ProductMembershipListLabels
  loading?: boolean
  meta?: PaginationMeta | null
  onPageChange?: (page: number) => void
  /** Hides checkboxes, drag handles and remove buttons. */
  readOnly?: boolean
  /** Controlled selection — the host renders the bulk actions that consume it. */
  selected?: string[]
  onSelectedChange?: (ids: string[]) => void
  onRemove?: (id: string) => void
  onRestore?: (id: string) => void
  /** Enables drag-to-reorder. Filtered views never reorder. */
  reorderable?: boolean
  /**
   * Persist a drag. `position` is the 0-based index across the whole set
   * (page offset already applied). A rejected promise rolls the row back.
   */
  onReorder?: (id: string, position: number) => Promise<unknown> | undefined
  /** The element a row's image and name render as — a link to the product page. */
  rowLink?: (row: ProductMembershipRow) => ReactElement
  /**
   * Extra columns between the product name and the remove button, for a
   * parent whose membership carries data of its own — a catalog's quantity
   * terms, say. Headers and cells are passed separately so the host stays in
   * charge of what a row means to it; both must return the same number of
   * cells or the table misaligns.
   */
  /**
   * Rows rendered beneath a product's own, spanning the same columns — a
   * catalog lists each variant's price this way, since one figure on the
   * product row names a single variant's deal and hides the others
   * (docs/plans/6.0-volume-pricing.md). Omitted by every other consumer, so
   * their rows are unchanged.
   */
  renderSubRows?: (row: ProductMembershipRow, layout: SubRowLayout) => ReactNode
  extraColumns?: {
    /**
     * How many columns this set contributes. Stated rather than counted from
     * the rendered headers, so a sub-row can span the columns it does not
     * fill without the table coming up short.
     */
    columnCount?: number
    headers: ReactNode
    renderCells: (row: ProductMembershipRow) => ReactNode
  }
}

/**
 * The shared membership table for "products in a grouping" panels —
 * categories, collections, catalogs, price lists. Headless: rows, selection
 * and every mutation come through props; the host owns data fetching, the
 * picker, confirms and save semantics (immediate writes or form state).
 *
 * Renders the client-side quick filter, the selectable rows with thumbnails,
 * optional drag-to-reorder with optimistic rollback, and pagination.
 */
export function ProductMembershipList({
  rows,
  labels,
  loading = false,
  meta,
  onPageChange,
  readOnly = false,
  selected = [],
  onSelectedChange,
  onRemove,
  onRestore,
  reorderable = false,
  onReorder,
  rowLink,
  renderSubRows,
  extraColumns,
}: ProductMembershipListProps) {
  const [query, setQuery] = useState('')

  // Local order mirrors the incoming rows so a drag re-renders instantly;
  // a resolved onReorder re-syncs through the next rows prop.
  const [order, setOrder] = useState<ProductMembershipRow[]>(rows)

  useEffect(() => {
    setOrder(rows)
  }, [rows])

  const sensors = useSensors(
    useSensor(PointerSensor, { activationConstraint: { distance: 5 } }),
    useSensor(KeyboardSensor, { coordinateGetter: sortableKeyboardCoordinates }),
  )

  const ids = useMemo(() => order.map((row) => row.id), [order])

  // Client-side quick filter over the current page. While a filter is active,
  // drag-reorder is disabled — reordering a filtered subset would compute
  // positions against the wrong neighbours.
  const trimmedQuery = query.trim().toLowerCase()
  const filtering = trimmedQuery.length > 0
  const visible = useMemo(
    () =>
      filtering
        ? order.filter((row) => (row.name ?? '').toLowerCase().includes(trimmedQuery))
        : order,
    [order, filtering, trimmedQuery],
  )

  // Rows a checkbox makes sense for — pending removals restore instead, and
  // locked rows cannot be removed.
  const selectableIds = useMemo(
    () => visible.filter((row) => row.pending !== 'removed' && !row.locked).map((row) => row.id),
    [visible],
  )
  const selectedSet = useMemo(() => new Set(selected), [selected])
  const allSelected = selectableIds.length > 0 && selectableIds.every((id) => selectedSet.has(id))

  function toggleSelected(id: string) {
    if (!onSelectedChange) return
    onSelectedChange(
      selectedSet.has(id) ? selected.filter((existing) => existing !== id) : [...selected, id],
    )
  }

  // Operate only on the currently-visible (filtered) rows so "select all"
  // never pulls in hidden products a later bulk action would touch unseen.
  function toggleAll() {
    if (!onSelectedChange) return
    if (allSelected) {
      const visibleSet = new Set(selectableIds)
      onSelectedChange(selected.filter((id) => !visibleSet.has(id)))
    } else {
      onSelectedChange([...new Set([...selected, ...selectableIds])])
    }
  }

  function handleDragEnd(event: DragEndEvent) {
    const { active, over } = event
    if (!over || active.id === over.id || !onReorder) return
    const from = order.findIndex((row) => row.id === active.id)
    const to = order.findIndex((row) => row.id === over.id)
    if (from === -1 || to === -1) return
    const previousOrder = order
    setOrder(arrayMove(order, from, to)) // optimistic
    // `to` is an index within the current page; the caller wants a 0-based
    // index across the whole grouping. `meta.from` is 1-based.
    const result = onReorder(String(active.id), (meta?.from ?? 1) - 1 + to)
    Promise.resolve(result).catch(() => setOrder(previousOrder))
  }

  const curatable = !readOnly

  // The leading cells are conditional, so the list states the shape rather
  // than leaving each caller to re-derive it and drift.
  const subRowLayout: SubRowLayout = {
    leadingCells: (curatable ? 1 : 0) + (reorderable ? 1 : 0),
    extraColumnCount: extraColumns?.columnCount ?? 0,
    trailingCells: 1,
  }

  if (loading) {
    return <p className="p-6 text-muted-foreground text-base">{labels.loading}</p>
  }

  if (order.length === 0) {
    return (
      <Empty>
        <EmptyHeader>
          <EmptyMedia variant="icon">
            <PackageIcon />
          </EmptyMedia>
          <EmptyTitle>{labels.empty}</EmptyTitle>
        </EmptyHeader>
      </Empty>
    )
  }

  // A single product column needs no heading; extra columns (prices) do.
  const showHeader = !!extraColumns

  return (
    <>
      <div className="flex items-center gap-3 border-border-subtle border-b px-4 py-3">
        {/* Select-all lives here when the table has no header row to hold it. */}
        {curatable && !showHeader && visible.length > 0 && (
          <Checkbox
            checked={allSelected}
            onCheckedChange={toggleAll}
            aria-label={labels.selectAll}
          />
        )}
        <SearchInput
          className="flex-1"
          value={query}
          onValueChange={setQuery}
          onKeyDown={(e) => e.key === 'Enter' && e.preventDefault()}
          placeholder={labels.filterPlaceholder}
          clearLabel={labels.clearFilter}
        />
      </div>
      {visible.length === 0 ? (
        <p className="p-6 text-muted-foreground text-base">{labels.noMatches}</p>
      ) : (
        <DndContext sensors={sensors} collisionDetection={closestCenter} onDragEnd={handleDragEnd}>
          <Table>
            {/* Without a header row, the column widths it set live here. */}
            {!showHeader && (
              <colgroup>
                {curatable && <col className="w-10" />}
                {reorderable && <col className="w-8" />}
                <col className="w-full" />
                <col className="w-10" />
              </colgroup>
            )}
            {showHeader && (
              <TableHeader>
                <TableRow>
                  {curatable && (
                    <TableHead className="w-10">
                      <Checkbox
                        checked={allSelected}
                        onCheckedChange={toggleAll}
                        aria-label={labels.selectAll}
                      />
                    </TableHead>
                  )}
                  {reorderable && <TableHead className="w-8" />}
                  {/* `w-full max-w-0`: table layout sizes a column to its
                    content, so a long product or variant name would push the
                    columns beside it out of the card — which clips them
                    rather than scrolling. This makes the product column take
                    whatever is left instead, and its content truncate. */}
                  <TableHead className="w-full max-w-0">{labels.columnProduct}</TableHead>
                  {extraColumns?.headers}
                  <TableHead className="w-10" />
                </TableRow>
              </TableHeader>
            )}
            <SortableContext items={ids} strategy={verticalListSortingStrategy}>
              {/* No border-t: TableHead draws the rule as an inset shadow,
                  and a border alongside it stacks into a 2px line. */}
              <TableBody>
                {visible.map((row) => (
                  <MembershipRow
                    key={row.id}
                    row={row}
                    curatable={curatable}
                    // Reorder only makes sense over the full page of settled
                    // rows; staged rows have no position yet.
                    reorderable={reorderable && curatable && !filtering && !row.pending}
                    showDragColumn={reorderable}
                    selected={selectedSet.has(row.id)}
                    onToggleSelected={() => toggleSelected(row.id)}
                    onRemove={onRemove ? () => onRemove(row.id) : undefined}
                    onRestore={onRestore ? () => onRestore(row.id) : undefined}
                    labels={labels}
                    rowLink={rowLink}
                    extraCells={extraColumns?.renderCells(row)}
                    subRows={renderSubRows?.(row, subRowLayout)}
                  />
                ))}
              </TableBody>
            </SortableContext>
          </Table>
        </DndContext>
      )}
      {meta && onPageChange && <Pagination inset meta={meta} onPageChange={onPageChange} />}
    </>
  )
}

function MembershipRow({
  row,
  curatable,
  reorderable,
  showDragColumn,
  selected,
  onToggleSelected,
  onRemove,
  onRestore,
  labels,
  rowLink,
  extraCells,
  subRows,
}: {
  row: ProductMembershipRow
  curatable: boolean
  reorderable: boolean
  showDragColumn: boolean
  selected: boolean
  onToggleSelected: () => void
  onRemove?: () => void
  onRestore?: () => void
  labels: ProductMembershipListLabels
  rowLink?: ProductMembershipListProps['rowLink']
  extraCells?: ReactNode
  subRows?: ReactNode
}) {
  const { attributes, listeners, setNodeRef, transform, transition, isDragging } = useSortable({
    id: row.id,
    disabled: !reorderable,
  })

  const removed = row.pending === 'removed'
  const added = row.pending === 'added'

  return (
    <>
      <tr
        ref={setNodeRef}
        style={{ transform: CSS.Transform.toString(transform), transition }}
        // Mirror <TableRow> styling — a plain <tr> is required so dnd-kit's
        // setNodeRef attaches (TableRow doesn't forward refs).
        className={cn(
          'group/row last:*:border-b-0 hover:bg-accent-strong/50',
          selected && 'bg-accent-strong/75 hover:bg-accent-strong-hover',
          isDragging && 'relative z-10 opacity-70',
          removed && 'opacity-60',
        )}
      >
        {curatable && (
          <TableCell>
            {!removed && !row.locked && (
              <Checkbox
                checked={selected}
                onCheckedChange={onToggleSelected}
                aria-label={labels.selectRow}
              />
            )}
          </TableCell>
        )}
        {showDragColumn && (
          <TableCell className="pr-0">
            {reorderable && <DragHandle attributes={attributes} listeners={listeners} />}
          </TableCell>
        )}
        <TableCell className="max-w-0">
          <ProductIdentity
            name={row.name}
            thumbnailUrl={row.thumbnailUrl}
            size="sm"
            struckThrough={removed}
            render={rowLink?.(row)}
            badges={
              added &&
              labels.pendingAddedBadge && (
                <Badge variant="secondary">{labels.pendingAddedBadge}</Badge>
              )
            }
          />
        </TableCell>
        {extraCells}
        <TableCell className="text-right">
          {curatable &&
            (removed
              ? onRestore && (
                  <Button
                    type="button"
                    variant="ghost"
                    size="icon"
                    onClick={onRestore}
                    aria-label={labels.restore ?? labels.remove}
                  >
                    <Undo2Icon className="size-4" />
                  </Button>
                )
              : onRemove &&
                !row.locked && (
                  <Button
                    type="button"
                    variant="destructive-ghost"
                    size="icon"
                    onClick={onRemove}
                    aria-label={labels.remove}
                  >
                    <XIcon className="size-4" />
                  </Button>
                ))}
        </TableCell>
      </tr>
      {/* Sub-rows sit outside the sortable <tr> so dragging a product still
        moves one row, and so a removed product's rows dim with it. */}
      {!removed && subRows}
    </>
  )
}

/**
 * Renders several `extraColumns` sets side by side, for a parent whose rows
 * carry more than one kind of data — a catalog states both what it charges for
 * a product and what quantities it may be ordered in.
 *
 * Composed here rather than at each call site because the contract being kept
 * is this file's: every set must emit the same number of header cells as body
 * cells, or the table misaligns.
 */
export function mergeExtraColumns(
  ...sets: NonNullable<ProductMembershipListProps['extraColumns']>[]
): NonNullable<ProductMembershipListProps['extraColumns']> {
  return {
    columnCount: sets.reduce((total, set) => total + (set.columnCount ?? 0), 0),
    headers: (
      <>
        {sets.map((set, index) => (
          // Column sets are positional and fixed for the life of the table —
          // there is no identity to key on but their order.
          // biome-ignore lint/suspicious/noArrayIndexKey: positional by nature
          <Fragment key={index}>{set.headers}</Fragment>
        ))}
      </>
    ),
    renderCells: (row: ProductMembershipRow) => (
      <>
        {sets.map((set, index) => (
          // biome-ignore lint/suspicious/noArrayIndexKey: positional by nature
          <Fragment key={index}>{set.renderCells(row)}</Fragment>
        ))}
      </>
    ),
  }
}
