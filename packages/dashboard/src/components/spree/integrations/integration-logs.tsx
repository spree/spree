import { ErrorState, RelativeTime, Skeleton, StatusBadge } from '@spree/dashboard-ui'
import { Link, useParams } from '@tanstack/react-router'
import { useId } from 'react'
import { useTranslation } from 'react-i18next'
import { useRecentIntegrationLogs } from '../../../hooks/use-integrations'
import { callOutcome, isFailedCall } from '../../../tables/integration-logs'

const LOGS_PATH = '/$storeId/settings/integrations/$integrationId/logs'

/**
 * The integration's latest calls, so the result of a connection test shows
 * where it was run. Each opens on the call log page, which holds the rest.
 */
export function IntegrationLogs({ integrationId }: { integrationId: string }) {
  const { t } = useTranslation()
  const headingId = useId()
  const { storeId } = useParams({ strict: false }) as { storeId: string }
  const { data, isLoading, error, refetch } = useRecentIntegrationLogs(integrationId)
  const logs = data?.data ?? []

  return (
    <section className="flex flex-col gap-3" aria-labelledby={headingId}>
      <div className="flex items-start justify-between gap-3">
        <div className="flex flex-col gap-1">
          <h3 id={headingId} className="font-medium text-base">
            {t('admin.integrations.logs.title')}
          </h3>
          <p className="text-muted-foreground text-xs">
            {t('admin.integrations.logs.recent_help')}
          </p>
        </div>
        <Link
          to={LOGS_PATH}
          params={{ storeId, integrationId }}
          className="link shrink-0 text-base"
        >
          {t('admin.integrations.logs.view_all')}
        </Link>
      </div>

      {isLoading ? (
        <Skeleton className="h-24 w-full" />
      ) : !data ? (
        <ErrorState
          title={t('admin.integrations.logs.load_failed')}
          error={error}
          onRetry={() => refetch()}
        />
      ) : logs.length === 0 ? (
        <p className="text-muted-foreground text-base">{t('admin.integrations.logs.empty')}</p>
      ) : (
        // One grid for every row, so the columns line up whatever each row's
        // time label says.
        <ul className="grid grid-cols-[minmax(0,1fr)_auto_auto_auto] gap-x-3 divide-y divide-border-subtle overflow-hidden rounded-xl border border-border-card">
          {logs.map((log) => (
            <li key={log.id} className="col-span-4 grid grid-cols-subgrid">
              <Link
                to={LOGS_PATH}
                params={{ storeId, integrationId }}
                search={{ log: log.id }}
                className="col-span-4 grid grid-cols-subgrid items-center px-3 py-2 text-base hover:bg-muted/50"
              >
                <span className="truncate font-mono text-sm">{log.operation}</span>
                <StatusBadge
                  status={isFailedCall(log) ? 'failed' : 'complete'}
                  label={String(callOutcome(log))}
                />
                <span className="text-right text-muted-foreground text-xs tabular-nums">
                  {t('admin.integrations.logs.duration', { count: log.duration_ms })}
                </span>
                <RelativeTime
                  iso={log.created_at}
                  className="text-right text-muted-foreground text-xs"
                />
              </Link>
            </li>
          ))}
        </ul>
      )}
    </section>
  )
}
