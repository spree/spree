import {
  Button,
  Dialog,
  DialogBody,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
  Field,
  FieldContent,
  FieldDescription,
  FieldLabel,
  FieldTitle,
  RadioGroup,
  RadioGroupItem,
  StableLabel,
} from '@spree/dashboard-ui'
import { DownloadIcon, FilterIcon, GlobeIcon } from '@spree/dashboard-ui/icons'
import type { TFunction } from 'i18next'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useExport } from '../hooks/use-export'
import { exportSearchParams } from '../lib/export-search-params'
import type { ResourceActionsContext } from './resource-table'

interface ExportButtonProps extends ResourceActionsContext {
  /**
   * Which dataset to export. A plain string rather than either SDK's union:
   * the operator's registry and a seller's allowlist are different sets, and
   * the server is what validates the value in both panels.
   */
  type: string
  /** Label shown on the button. Defaults to the translated "Export" action. */
  label?: string
}

type Selection = 'filtered' | 'all'

interface ExportRecordButtonProps {
  /** Which dataset to export; see `ExportButton`. */
  type: string
  /** Ransack filter naming the records, as `search_params` on the export. */
  searchParams: Record<string, unknown>
  /** Label shown on the button. Defaults to the translated "Export" action. */
  label?: string
  /** Optional size for the button. Defaults to "sm". */
  size?: 'sm' | 'default' | 'lg'
}

/**
 * Export from a record's own page — one price list's prices, one promotion's
 * coupon codes. The page has already decided what the file holds, so one
 * click queues it; the filtered-or-all dialog is the table's concern.
 */
export function ExportRecordButton({ type, searchParams, label, size }: ExportRecordButtonProps) {
  const { t } = useTranslation()
  const exportMutation = useExport()

  const idle = label ?? t('admin.actions.export')
  const exporting = t('admin.actions.exporting')

  return (
    <Button
      type="button"
      size={size ?? 'sm'}
      variant="outline"
      onClick={() =>
        exportMutation.mutate({
          type,
          record_selection: 'filtered',
          search_params: searchParams,
          results_url: window.location.href,
        })
      }
      disabled={exportMutation.isPending}
    >
      <DownloadIcon className="size-4" />
      <StableLabel reserve={[exporting, idle]}>
        {exportMutation.isPending ? exporting : idle}
      </StableLabel>
    </Button>
  )
}

export function ExportButton({
  type,
  label,
  pinnedParams,
  filters,
  search,
  searchParam,
  columns,
  totalCount,
}: ExportButtonProps) {
  const { t } = useTranslation()
  const [open, setOpen] = useState(false)
  const [selection, setSelection] = useState<Selection>('filtered')
  const exportMutation = useExport()

  // Exactly what the list shows: its pinned params, the open tab's, the
  // search and the filters.
  const search_params = exportSearchParams({ pinnedParams, filters, columns, search, searchParam })
  const hasActiveFilter = Object.keys(search_params).length > 0

  function handleExport() {
    exportMutation.mutate({
      type,
      record_selection: selection,
      search_params: selection === 'filtered' ? search_params : undefined,
      // Where the done email sends the user back to, for an export too slow to
      // wait on. Read off the live location rather than built from a
      // configured host: a panel may be mounted under a path (`/sellers`,
      // `/dashboard`) as easily as on a host of its own, and only the page
      // itself knows which. The store's allowed origins decide whether the
      // server trusts it.
      results_url: window.location.href,
    })
    setOpen(false)
  }

  return (
    <>
      {/* Desktop only: picking a dataset, waiting on the job and opening
          the file is desk work, and the button is one of the things that
          pushed the toolbar onto a third row on a phone. */}
      <Button
        type="button"
        size="sm"
        variant="outline"
        className="hidden h-[2.125rem] lg:inline-flex"
        onClick={() => setOpen(true)}
        disabled={exportMutation.isPending}
      >
        <DownloadIcon className="size-4" />
        {label ?? t('admin.actions.export')}
      </Button>

      <Dialog open={open} onOpenChange={setOpen}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>{t('admin.components.export_button.title')}</DialogTitle>
            <DialogDescription>{t('admin.components.export_button.description')}</DialogDescription>
          </DialogHeader>

          <DialogBody>
            <RadioGroup
              value={selection}
              onValueChange={(value) => setSelection(value as Selection)}
            >
              <ChoiceCard
                value="filtered"
                icon={<FilterIcon className="size-4" />}
                title={t('admin.components.export_button.filtered.title')}
                description={describeFiltered(t, hasActiveFilter, totalCount)}
              />
              <ChoiceCard
                value="all"
                icon={<GlobeIcon className="size-4" />}
                title={t('admin.components.export_button.all.title')}
                description={t('admin.components.export_button.all.description')}
              />
            </RadioGroup>
          </DialogBody>

          <DialogFooter>
            <Button variant="outline" onClick={() => setOpen(false)}>
              {t('admin.actions.cancel')}
            </Button>
            <Button onClick={handleExport} disabled={exportMutation.isPending}>
              {exportMutation.isPending ? t('admin.actions.exporting') : t('admin.actions.export')}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </>
  )
}

function describeFiltered(
  t: TFunction,
  hasActiveFilter: boolean,
  totalCount: number | undefined,
): string {
  if (!hasActiveFilter) return t('admin.components.export_button.filtered.no_filter')
  if (totalCount === undefined) return t('admin.components.export_button.filtered.unknown_count')
  return t('admin.components.export_button.filtered.count', {
    count: totalCount,
    formattedCount: totalCount.toLocaleString(),
  })
}

function ChoiceCard({
  value,
  icon,
  title,
  description,
}: {
  value: string
  icon?: React.ReactNode
  title: string
  description: string
}) {
  return (
    <FieldLabel>
      <Field orientation="horizontal">
        {icon && <span className="mt-0.5 text-muted-foreground">{icon}</span>}
        <FieldContent>
          <FieldTitle>{title}</FieldTitle>
          <FieldDescription>{description}</FieldDescription>
        </FieldContent>
        <RadioGroupItem value={value} />
      </Field>
    </FieldLabel>
  )
}
