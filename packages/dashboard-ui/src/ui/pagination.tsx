import { useTranslation } from 'react-i18next'
import { cn } from '../lib/utils'
import { ChevronLeftIcon, ChevronRightIcon } from '../spree/icons'
import { Button } from './button'
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from './select'

interface PaginationMeta {
  page: number
  limit: number
  count: number
  pages: number
  from: number
  to: number
  previous: number | null
  next: number | null
}

interface PaginationProps {
  meta: PaginationMeta
  onPageChange: (page: number) => void
  onPageSizeChange?: (size: number) => void
  pageSizeOptions?: number[]
  /**
   * For the foot of a card whose table runs edge to edge: a divider above and
   * padding on every side, so the range and buttons don't touch the card edge.
   */
  inset?: boolean
}

/**
 * The page numbers to offer: the first, the last and those around the current
 * one, with `null` where numbers are left out. Long lists always give seven
 * entries, so the buttons stay in place while paging.
 */
function pageNumbers(page: number, pages: number): (number | null)[] {
  const range = (from: number, to: number) =>
    Array.from({ length: to - from + 1 }, (_, index) => from + index)

  if (pages <= 7) return range(1, pages)
  if (page <= 4) return [...range(1, 5), null, pages]
  if (page >= pages - 3) return [1, null, ...range(pages - 4, pages)]
  return [1, null, ...range(page - 1, page + 1), null, pages]
}

export function Pagination({
  meta,
  onPageChange,
  onPageSizeChange,
  pageSizeOptions = [10, 20, 25, 30, 50],
  inset = false,
}: PaginationProps) {
  const { t } = useTranslation()
  const showPageSize = Boolean(onPageSizeChange) && meta.count > 0
  const showPageNav = meta.pages > 1

  if (!showPageSize && !showPageNav) return null

  return (
    <div
      className={cn(
        '@container flex items-center justify-between gap-4 text-base text-muted-foreground tabular-nums',
        inset ? 'border-border-subtle border-t px-5 py-3' : 'ps-5 pe-1 py-3',
      )}
    >
      <div className="whitespace-nowrap">
        {t('admin.components.pagination.range', {
          from: meta.from,
          to: meta.to,
          count: meta.count,
        })}
      </div>
      <div className="flex items-center gap-2 sm:gap-5">
        {showPageSize && (
          <div className="hidden items-center gap-2 sm:flex">
            <span>{t('admin.components.pagination.rows_per_page')}</span>
            <Select
              value={`${meta.limit}`}
              onValueChange={(value) => onPageSizeChange?.(Number(value))}
            >
              <SelectTrigger className="h-8 w-auto gap-1.5 border-transparent bg-secondary px-3 font-medium shadow-none hover:bg-accent-strong">
                <SelectValue />
              </SelectTrigger>
              <SelectContent side="top">
                {pageSizeOptions.map((size) => (
                  <SelectItem key={size} value={`${size}`}>
                    {size}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </div>
        )}
        {showPageNav && (
          <nav
            aria-label={t('admin.common.page_of', { page: meta.page, total: meta.pages })}
            className="flex items-center gap-0.5"
          >
            <Button
              type="button"
              size="icon-sm"
              variant="ghost"
              className="size-9 sm:size-8"
              disabled={!meta.previous}
              onClick={() => meta.previous && onPageChange(meta.previous)}
            >
              <span className="sr-only">{t('admin.components.pagination.previous_page')}</span>
              <ChevronLeftIcon className="rtl:rotate-180" />
            </Button>
            <span className="whitespace-nowrap px-1.5 @2xl:hidden">
              {t('admin.common.page_of', { page: meta.page, total: meta.pages })}
            </span>
            <div className="hidden items-center gap-0.5 @2xl:flex">
              {pageNumbers(meta.page, meta.pages).map((number, index) =>
                number === null ? (
                  // biome-ignore lint/suspicious/noArrayIndexKey: a gap has no identity but its place
                  <span key={`gap-${index}`} aria-hidden className="w-8 text-center">
                    …
                  </span>
                ) : (
                  <Button
                    key={number}
                    type="button"
                    size="sm"
                    variant="ghost"
                    aria-label={t('admin.common.page_of', { page: number, total: meta.pages })}
                    aria-current={number === meta.page ? 'page' : undefined}
                    className="min-w-8 px-2 font-normal aria-[current=page]:bg-accent-strong aria-[current=page]:font-medium aria-[current=page]:text-foreground"
                    onClick={() => number !== meta.page && onPageChange(number)}
                  >
                    {number}
                  </Button>
                ),
              )}
            </div>
            <Button
              type="button"
              size="icon-sm"
              variant="ghost"
              className="size-9 sm:size-8"
              disabled={!meta.next}
              onClick={() => meta.next && onPageChange(meta.next)}
            >
              <span className="sr-only">{t('admin.components.pagination.next_page')}</span>
              <ChevronRightIcon className="rtl:rotate-180" />
            </Button>
          </nav>
        )}
      </div>
    </div>
  )
}

export type { PaginationMeta }
