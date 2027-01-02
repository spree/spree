import type { Integration, IntegrationLog } from '@spree/admin-sdk'
import {
  PageHeader,
  type ResourceSearch,
  ResourceTable,
  resourceSearchSchema,
} from '@spree/dashboard-core'
import {
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  CopyToClipboardButton,
  cn,
  ErrorState,
  RelativeTime,
  ResourceLayout,
  Sheet,
  SheetContent,
  SheetHeader,
  SheetTitle,
  Skeleton,
  StatItem,
  StatusBadge,
  useRowClickBridge,
} from '@spree/dashboard-ui'
import { createFileRoute, useNavigate } from '@tanstack/react-router'
import { lazy, type ReactNode, Suspense } from 'react'
import { useTranslation } from 'react-i18next'
import { z } from 'zod/v4'
import {
  useIntegration,
  useIntegrationLog,
  useIntegrationLogsFetcher,
} from '../../../../../hooks/use-integrations'
import { callOutcome, isFailedCall } from '../../../../../tables/integration-logs'

// The JSON viewer is ~30 KB gzip; it only matters once a call is opened.
const JsonValueView = lazy(() =>
  import('@spree/dashboard-ui/spree/json-value-view').then((m) => ({ default: m.JsonValueView })),
)

// `page`/`sort`/`filters`/`search` drive the table; `log` is the call whose
// sheet is open, so a call can be linked to and survives a reload.
const logsSearchSchema = resourceSearchSchema.extend({
  log: z.string().optional(),
})

export const Route = createFileRoute(
  '/_authenticated/$storeId/settings/integrations/$integrationId/logs',
)({
  validateSearch: logsSearchSchema,
  component: IntegrationLogsPage,
})

function IntegrationLogsPage() {
  const { t } = useTranslation()
  const { integrationId } = Route.useParams()
  const { data: integration, isLoading, error, refetch } = useIntegration(integrationId)

  if (isLoading) {
    return <p className="text-muted-foreground">{t('admin.common.loading')}</p>
  }
  if (error || !integration) {
    return (
      <ErrorState
        title={t('admin.integrations.logs.load_failed')}
        description={error instanceof Error ? error.message : undefined}
        onRetry={() => refetch()}
      />
    )
  }
  return <IntegrationLogsBody integration={integration} />
}

function IntegrationLogsBody({ integration }: { integration: Integration }) {
  const { t } = useTranslation()
  const search = Route.useSearch() as z.infer<typeof logsSearchSchema>
  const navigate = useNavigate()

  // `replace` so opening and closing a call adds no history entry, and the
  // back arrow leaves the page instead of reopening the sheet.
  const openLog = (id: string) =>
    navigate({
      search: (prev: Record<string, unknown>) => ({ ...prev, log: id }) as never,
      replace: true,
    })
  const closeLog = () =>
    navigate({
      search: (prev: Record<string, unknown>) => {
        const { log: _log, ...rest } = prev
        return rest as never
      },
      replace: true,
    })

  return (
    <>
      <ResourceLayout
        header={
          <PageHeader
            title={t('admin.integrations.logs.page_title', { name: integration.name })}
            description={t('admin.integrations.logs.help')}
            backTo="settings/integrations"
          />
        }
        main={
          <>
            <CallLogSummary integration={integration} />
            <CallLogTable integrationId={integration.id} onSelect={openLog} searchParams={search} />
          </>
        }
      />
      {search.log && (
        <CallDetailSheet
          integrationId={integration.id}
          logId={search.log}
          onOpenChange={(open) => !open && closeLog()}
        />
      )}
    </>
  )
}

/** Calls and failure rate over everything the log still holds. */
function CallLogSummary({ integration }: { integration: Integration }) {
  const { t, i18n } = useTranslation()
  const total = integration.call_log_count ?? 0
  const failed = integration.failed_call_log_count ?? 0
  const rate = total > 0 ? failed / total : 0
  const formattedRate = new Intl.NumberFormat(i18n.language, {
    style: 'percent',
    maximumFractionDigits: 1,
  }).format(rate)

  return (
    <div className="grid grid-cols-2 gap-3">
      <StatItem label={t('admin.integrations.logs.metric_calls')} value={total} />
      <StatItem
        label={t('admin.integrations.logs.metric_failure_rate')}
        value={
          <span className={cn(failed > 0 && 'text-destructive')}>
            {total > 0 ? formattedRate : '—'}
          </span>
        }
      />
    </div>
  )
}

function CallLogTable({
  integrationId,
  onSelect,
  searchParams,
}: {
  integrationId: string
  onSelect: (logId: string) => void
  searchParams: ResourceSearch
}) {
  // The operation cell carries `data-integration-log-id`; bridging here keeps
  // the cells free of handlers and survives paging.
  useRowClickBridge('data-integration-log-id', onSelect)
  const fetchLogs = useIntegrationLogsFetcher(integrationId)

  return (
    <ResourceTable<IntegrationLog>
      hideHeader
      tableKey="integration-logs"
      // Prefixed by store, this matches what Test connection invalidates.
      queryKey={['integrations', integrationId, 'logs']}
      queryFn={fetchLogs}
      searchParams={searchParams}
    />
  )
}

function CallDetailSheet({
  integrationId,
  logId,
  onOpenChange,
}: {
  integrationId: string
  logId: string
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const { data: log, isLoading, error, refetch } = useIntegrationLog(integrationId, logId)

  return (
    <Sheet open onOpenChange={onOpenChange}>
      <SheetContent className="sm:max-w-2xl">
        <SheetHeader>
          <SheetTitle>{t('admin.integrations.logs.detail_title')}</SheetTitle>
        </SheetHeader>
        <div className="flex min-h-0 flex-1 flex-col gap-4 overflow-y-auto p-5">
          {isLoading ? (
            <Skeleton className="h-40 w-full" />
          ) : !log ? (
            // A bookmarked call may have been purged since.
            <ErrorState
              title={t('admin.integrations.logs.call_load_failed')}
              error={error}
              onRetry={() => refetch()}
            />
          ) : (
            <>
              <Card>
                <CardContent className="p-0">
                  <dl className="divide-y divide-border-subtle">
                    <DetailRow
                      label={t('admin.integrations.logs.columns.operation')}
                      value={<code className="font-mono text-xs">{log.operation}</code>}
                    />
                    <DetailRow
                      label={t('admin.fields.status.label')}
                      value={
                        isFailedCall(log) ? (
                          <StatusBadge
                            status="failed"
                            label={t('admin.integrations.logs.status.failed')}
                          />
                        ) : (
                          <StatusBadge
                            status="complete"
                            label={t('admin.integrations.logs.status.succeeded')}
                          />
                        )
                      }
                    />
                    <DetailRow
                      label={t('admin.integrations.logs.columns.code')}
                      value={<code className="font-mono text-xs">{callOutcome(log)}</code>}
                    />
                    <DetailRow
                      label={t('admin.integrations.logs.columns.duration')}
                      value={t('admin.integrations.logs.duration', { count: log.duration_ms })}
                    />
                    <DetailRow
                      label={t('admin.integrations.logs.columns.time')}
                      value={<RelativeTime iso={log.created_at} />}
                    />
                  </dl>
                </CardContent>
              </Card>
              {/* The API leaves the bodies out for a role without the permission they need. */}
              {'request' in log ? (
                <>
                  <BodyCard
                    title={t('admin.integrations.logs.request')}
                    copyLabel={t('admin.integrations.logs.copy_request')}
                    body={log.request}
                  />
                  <BodyCard
                    title={t('admin.integrations.logs.response')}
                    copyLabel={t('admin.integrations.logs.copy_response')}
                    body={log.response}
                  />
                </>
              ) : (
                <Card>
                  <CardContent className="p-5 text-base text-muted-foreground">
                    {t('admin.integrations.logs.bodies_hidden')}
                  </CardContent>
                </Card>
              )}
            </>
          )}
        </div>
      </SheetContent>
    </Sheet>
  )
}

/** A recorded body as a JSON tree, or a dash when none was sent or received. */
function BodyCard({ title, copyLabel, body }: { title: string; copyLabel: string; body: unknown }) {
  const empty = body === null || body === undefined

  return (
    <Card>
      <CardHeader className="flex flex-row items-center justify-between">
        <CardTitle className="text-base">{title}</CardTitle>
        {!empty && (
          <CopyToClipboardButton value={JSON.stringify(body, null, 2)} aria-label={copyLabel} />
        )}
      </CardHeader>
      <CardContent>
        {empty ? (
          <span className="text-muted-foreground">—</span>
        ) : typeof body === 'object' ? (
          <Suspense fallback={<Skeleton className="h-40 w-full rounded-md" />}>
            <JsonValueView value={body} />
          </Suspense>
        ) : (
          <pre className="overflow-x-auto rounded-xl border border-border-card bg-muted/40 p-4 font-mono text-xs break-all whitespace-pre-wrap">
            {String(body)}
          </pre>
        )}
      </CardContent>
    </Card>
  )
}

function DetailRow({ label, value }: { label: string; value: ReactNode }) {
  return (
    <div className="flex flex-row items-start justify-between gap-4 px-5 py-3">
      <dt className="text-base text-muted-foreground">{label}</dt>
      <dd className="max-w-full text-right text-base">{value}</dd>
    </div>
  )
}
