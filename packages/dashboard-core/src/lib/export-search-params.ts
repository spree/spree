import { filtersToRansack } from './filters-to-ransack'
import type { ColumnDef, FilterRule } from './table-registry'

/** List request params that shape the response rather than filter it. */
const NON_FILTER_PARAMS = new Set(['page', 'limit', 'expand', 'sort', 'fields'])

/**
 * The Ransack predicates among a list's fixed request params — the page's
 * pinned params and the open tab's — leaving out paging, sorting and
 * expansion, which an export does not take.
 */
export function pinnedRansackParams(params?: Record<string, unknown>): Record<string, unknown> {
  return Object.fromEntries(
    Object.entries(params ?? {}).filter(
      ([key, value]) => !NON_FILTER_PARAMS.has(key) && value !== undefined,
    ),
  )
}

interface ExportSearchParamsInput {
  pinnedParams?: Record<string, unknown>
  filters: FilterRule[]
  columns: ColumnDef[]
  search: string
  searchParam: string
}

/**
 * What a filtered export sends as `search_params`: exactly what the list
 * shows. The search and then the merchant's filters are applied over the
 * pinned params, in the order the list request applies them, so a filter on
 * the search param wins in both.
 */
export function exportSearchParams({
  pinnedParams,
  filters,
  columns,
  search,
  searchParam,
}: ExportSearchParamsInput): Record<string, unknown> {
  const params = pinnedRansackParams(pinnedParams)
  if (search.trim()) params[searchParam] = search.trim()
  return Object.assign(params, filtersToRansack(filters, columns))
}
