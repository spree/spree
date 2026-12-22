import { zodResolver } from '@hookform/resolvers/zod'
import type { DataFeed, DataFeedFile } from '@spree/admin-sdk'
import {
  Can,
  LocaleLabel,
  mapSpreeErrorsToForm,
  PageHeader,
  Slot,
  Subject,
  usePermissions,
} from '@spree/dashboard-core'
import {
  ActiveBadge,
  Alert,
  AlertDescription,
  Badge,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  CopyToClipboardButton,
  Empty,
  EmptyHeader,
  EmptyMedia,
  EmptyTitle,
  ErrorState,
  RelativeTime,
  ResourceLayout,
  Section,
  SectionHeader,
  SectionTitle,
  Sheet,
  SheetContent,
  SheetFooter,
  SheetHeader,
  SheetTitle,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
  Tooltip,
  TooltipContent,
  TooltipTrigger,
} from '@spree/dashboard-ui'
import { AlertTriangleIcon, PencilIcon, RotateCcwIcon, RssIcon } from '@spree/dashboard-ui/icons'
import { createFileRoute, Link, useNavigate } from '@tanstack/react-router'
import { type ReactNode, useEffect, useState } from 'react'
import { useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { z } from 'zod/v4'
import { DataFeedFileBadge } from '../../../../../components/spree/data-feed-file-badge'
import { DataFeedFormFields } from '../../../../../components/spree/data-feed-form'
import { DataFeedTypeLabel } from '../../../../../components/spree/data-feed-type-label'
import {
  useDataFeed,
  useDeleteDataFeed,
  useRegenerateDataFeed,
  useUpdateDataFeed,
} from '../../../../../hooks/use-data-feeds'
import { useStoreSettings } from '../../../../../hooks/use-store-settings'
import {
  type DataFeedRun,
  dataFeedFileState,
  dataFeedRun,
} from '../../../../../lib/data-feed-files'
import {
  type DataFeedFormValues,
  dataFeedFormSchema,
  dataFeedToFormValues,
  dataFeedValuesToParams,
} from '../../../../../schemas/data-feed'

// A large catalog takes minutes, and without a job worker a run never ends.
const RUN_WATCH_LIMIT = 5 * 60 * 1000

const detailSearchSchema = z.object({ edit: z.coerce.boolean().optional() })

export const Route = createFileRoute('/_authenticated/$storeId/settings/product-feeds/$dataFeedId')(
  {
    validateSearch: detailSearchSchema,
    component: ProductFeedPage,
  },
)

function ProductFeedPage() {
  const { t } = useTranslation()
  const { dataFeedId } = Route.useParams()
  // The page opens on a feed that may have just been created, so it starts out
  // waiting for files that were never written.
  const [run, setRun] = useState<DataFeedRun | null>({ after: null })
  const { data: feed, isLoading, error, refetch } = useDataFeed(dataFeedId, run)

  useEffect(() => {
    if (!run) return
    const timer = setTimeout(() => setRun(null), RUN_WATCH_LIMIT)
    return () => clearTimeout(timer)
  }, [run])

  if (isLoading) {
    return <p className="text-muted-foreground">{t('admin.common.loading')}</p>
  }
  // A failed poll keeps the page, and any open edit sheet, on the last answer.
  if (!feed) {
    return (
      <ErrorState
        title={t('admin.data_feeds.load_failed')}
        description={error instanceof Error ? error.message : undefined}
        onRetry={() => refetch()}
      />
    )
  }
  return <ProductFeedBody feed={feed} run={run} onRunRequested={setRun} />
}

function ProductFeedBody({
  feed,
  run,
  onRunRequested,
}: {
  feed: DataFeed
  run: DataFeedRun | null
  onRunRequested: (run: DataFeedRun) => void
}) {
  const { t } = useTranslation()
  const { storeId } = Route.useParams()
  const { edit } = Route.useSearch()
  const navigate = useNavigate()
  const { data: store } = useStoreSettings()
  const deleteMutation = useDeleteDataFeed()
  const regenerateMutation = useRegenerateDataFeed()
  const { permissions } = usePermissions()

  // Replaced, so the page's back arrow leaves the page instead of reopening
  // the sheet.
  const setEditing = (editing: boolean) =>
    navigate({ search: (editing ? { edit: true } : {}) as never, replace: true })

  async function handleDelete() {
    await deleteMutation.mutateAsync(feed.id)
    navigate({ to: '/$storeId/settings/product-feeds', params: { storeId } })
  }

  function handleRegenerate() {
    const nextRun = dataFeedRun(feed.files)
    regenerateMutation.mutate(feed.id, { onSuccess: () => onRunRequested(nextRun) })
  }

  return (
    <>
      <ResourceLayout
        header={
          <PageHeader
            title={feed.name}
            subtitle={<DataFeedTypeLabel type={feed.type} />}
            backTo="settings/product-feeds"
            docsPath="settings/product-feeds"
            resource={feed}
            endpoint={`/api/v3/admin/data_feeds/${feed.id}`}
            onDelete={permissions.can('destroy', Subject.DataFeed) ? handleDelete : undefined}
            deleteConfirmTitle={t('admin.data_feeds.delete_confirm.title')}
            deleteConfirmMessage={t('admin.data_feeds.delete_confirm.message', { name: feed.name })}
            actions={
              <Can I="update" a={Subject.DataFeed}>
                {feed.active && (
                  <Button
                    variant="outline"
                    onClick={handleRegenerate}
                    disabled={regenerateMutation.isPending}
                  >
                    <RotateCcwIcon className="size-4" />
                    {t('admin.data_feeds.regenerate')}
                  </Button>
                )}
                <Button variant="outline" onClick={() => setEditing(true)}>
                  <PencilIcon className="size-4" />
                  {t('admin.actions.edit')}
                </Button>
              </Can>
            }
          />
        }
        main={
          <>
            {store && !store.storefront_url && (
              <Alert variant="warning">
                <AlertTriangleIcon />
                <AlertDescription>
                  <span>
                    {t('admin.data_feeds.storefront_url_notice.text')}{' '}
                    <Link to="/$storeId/settings/storefront" params={{ storeId }} className="link">
                      {t('admin.data_feeds.storefront_url_notice.link')}
                    </Link>
                  </span>
                </AlertDescription>
              </Alert>
            )}
            <FilesSection feed={feed} run={run} />
          </>
        }
        sidebar={
          <>
            <DetailsCard feed={feed} />
            <Slot name="data_feed.form_sidebar" context={{ dataFeed: feed }} />
          </>
        }
      />
      {edit && (
        <EditDataFeedSheet
          feed={feed}
          onClose={() => setEditing(false)}
          onActivated={() => onRunRequested({ after: null })}
        />
      )}
    </>
  )
}

function FilesSection({ feed, run }: { feed: DataFeed; run: DataFeedRun | null }) {
  const { t } = useTranslation()
  const files = feed.files ?? []

  let emptyMessage = t('admin.data_feeds.files.empty')
  if (!feed.active) emptyMessage = t('admin.data_feeds.files.empty_inactive')
  else if (run) emptyMessage = t('admin.data_feeds.files.empty_generating')

  return (
    <Section>
      <SectionHeader>
        <SectionTitle>
          <RssIcon />
          {t('admin.data_feeds.files.title')}
          {files.length > 0 && <Badge variant="outline">{files.length}</Badge>}
        </SectionTitle>
      </SectionHeader>

      <Card>
        {files.length === 0 ? (
          <CardContent>
            <Empty className="p-4">
              <EmptyHeader>
                <EmptyMedia variant="icon">
                  <RssIcon />
                </EmptyMedia>
                <EmptyTitle>{emptyMessage}</EmptyTitle>
              </EmptyHeader>
            </Empty>
          </CardContent>
        ) : (
          <Table roundedTop>
            <TableHeader>
              <TableRow>
                <TableHead>{t('admin.data_feeds.files.market')}</TableHead>
                <TableHead>{t('admin.fields.status.label')}</TableHead>
                <TableHead className="text-right">{t('admin.data_feeds.files.items')}</TableHead>
                <TableHead>{t('admin.data_feeds.files.generated_at')}</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {files.map((file) => (
                <FileRow key={file.id} file={file} run={run} />
              ))}
            </TableBody>
          </Table>
        )}
      </Card>
    </Section>
  )
}

function FileRow({ file, run }: { file: DataFeedFile; run: DataFeedRun | null }) {
  const { t, i18n } = useTranslation()

  return (
    <TableRow>
      <TableCell>
        <div>
          <span className="font-medium">{file.market_name}</span>{' '}
          <span className="text-muted-foreground">
            <LocaleLabel code={file.locale} />
          </span>
        </div>
        {file.storefront_url && (
          <div className="flex items-center gap-1.5">
            <Tooltip>
              <TooltipTrigger asChild>
                <button
                  type="button"
                  className="max-w-64 cursor-help truncate rounded-sm font-mono text-muted-foreground text-xs"
                >
                  {file.storefront_url}
                </button>
              </TooltipTrigger>
              <TooltipContent className="break-all">{file.storefront_url}</TooltipContent>
            </Tooltip>
            <CopyToClipboardButton
              value={file.storefront_url}
              aria-label={t('admin.data_feeds.files.copy_address_aria', {
                market: file.market_name,
                language: file.locale,
              })}
            />
          </div>
        )}
      </TableCell>
      <TableCell>
        <DataFeedFileBadge state={dataFeedFileState(file, run)} />
      </TableCell>
      <TableCell className="text-right tabular-nums">
        {file.item_count.toLocaleString(i18n.language)}
      </TableCell>
      <TableCell>{file.generated_at ? <RelativeTime iso={file.generated_at} /> : '—'}</TableCell>
    </TableRow>
  )
}

function DetailsCard({ feed }: { feed: DataFeed }) {
  const { t } = useTranslation()

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.data_feeds.details_title')}</CardTitle>
      </CardHeader>
      <CardContent className="p-0">
        <dl className="flex flex-col divide-y divide-border-subtle">
          <DetailRow label={t('admin.fields.status.label')}>
            <ActiveBadge
              active={feed.active}
              activeLabel={t('admin.fields.active.label')}
              inactiveLabel={t('admin.data_feeds.inactive')}
            />
          </DetailRow>
          <DetailRow label={t('admin.fields.slug.label')}>
            <span className="break-all">{feed.slug}</span>
          </DetailRow>
          <DetailRow label={t('admin.fields.created_at.label')}>
            <RelativeTime iso={feed.created_at} />
          </DetailRow>
        </dl>
      </CardContent>
    </Card>
  )
}

function DetailRow({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div className="flex items-start justify-between gap-4 px-4 py-3">
      <dt className="text-base text-muted-foreground">{label}</dt>
      <dd className="text-right text-base">{children}</dd>
    </div>
  )
}

function EditDataFeedSheet({
  feed,
  onClose,
  onActivated,
}: {
  feed: DataFeed
  onClose: () => void
  onActivated: () => void
}) {
  const { t } = useTranslation()
  const updateMutation = useUpdateDataFeed(feed.id)
  const form = useForm<DataFeedFormValues>({
    resolver: zodResolver(dataFeedFormSchema),
    defaultValues: dataFeedToFormValues(feed),
  })

  async function onSubmit(values: DataFeedFormValues) {
    try {
      await updateMutation.mutateAsync(dataFeedValuesToParams(values))
      if (values.active && !feed.active) onActivated()
      onClose()
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  return (
    <Sheet open onOpenChange={(open) => !open && onClose()}>
      <SheetContent className="sm:max-w-xl">
        <SheetHeader>
          <SheetTitle>{t('admin.data_feeds.edit_title')}</SheetTitle>
        </SheetHeader>
        <form onSubmit={form.handleSubmit(onSubmit)} className="flex min-h-0 flex-1 flex-col">
          <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-4">
            <DataFeedFormFields form={form} />
          </div>
          <SheetFooter>
            <Button
              type="button"
              variant="outline"
              onClick={onClose}
              disabled={form.formState.isSubmitting}
            >
              {t('admin.actions.cancel')}
            </Button>
            <Button type="submit" disabled={form.formState.isSubmitting || !form.formState.isDirty}>
              {form.formState.isSubmitting ? t('admin.actions.saving') : t('admin.actions.save')}
            </Button>
          </SheetFooter>
        </form>
      </SheetContent>
    </Sheet>
  )
}
