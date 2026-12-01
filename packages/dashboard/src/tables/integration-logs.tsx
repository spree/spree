import type { IntegrationLog } from '@spree/admin-sdk'
import { defineTable } from '@spree/dashboard-core'
import { RelativeTime, StatusBadge } from '@spree/dashboard-ui'
import { ListIcon } from '@spree/dashboard-ui/icons'
import i18n from 'i18next'

/** A call the service refused, by status or by an error in its answer, or one nothing answered: the API's `failed` rule. */
export function isFailedCall(log: Pick<IntegrationLog, 'status' | 'error'>) {
  return log.status === null || log.status >= 400 || log.error !== null
}

/** The call's status code, or what failed when nothing answered. */
export function callOutcome(log: Pick<IntegrationLog, 'status' | 'error'>) {
  return log.status ?? log.error ?? i18n.t('admin.integrations.logs.no_answer')
}

defineTable<IntegrationLog>('integration-logs', {
  title: i18n.t('admin.integrations.logs.title'),
  searchParam: 'operation_cont',
  searchPlaceholder: i18n.t('admin.integrations.logs.operation_filter'),
  defaultSort: { field: 'created_at', direction: 'desc' },
  emptyIcon: <ListIcon className="size-8 text-muted-foreground" />,
  emptyMessage: i18n.t('admin.integrations.logs.empty'),
  columns: [
    {
      key: 'operation',
      label: i18n.t('admin.integrations.logs.columns.operation'),
      sortable: true,
      default: true,
      render: (log) => (
        <button
          type="button"
          // The row-click target: the page opens the call through
          // `useRowClickBridge('data-integration-log-id', …)`.
          data-integration-log-id={log.id}
          className="font-mono text-xs underline-offset-2 hover:underline focus-visible:rounded focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"
        >
          {log.operation}
        </button>
      ),
    },
    {
      // A scope, not a predicate on `status`: a failed call is a refusal or no
      // answer at all, which no single comparison covers.
      key: 'failed',
      label: i18n.t('admin.fields.status.label'),
      ransackAttribute: 'failed',
      ransackScope: true,
      sortable: false,
      default: true,
      filterable: true,
      filterType: 'boolean',
      booleanLabels: {
        true: i18n.t('admin.integrations.logs.status.failed'),
        false: i18n.t('admin.integrations.logs.status.succeeded'),
      },
      // The same statuses as the cells below, so a failed call's dot is red.
      booleanStatuses: { true: 'failed', false: 'complete' },
      quickFilter: true,
      render: (log) =>
        isFailedCall(log) ? (
          <StatusBadge status="failed" label={i18n.t('admin.integrations.logs.status.failed')} />
        ) : (
          <StatusBadge
            status="complete"
            label={i18n.t('admin.integrations.logs.status.succeeded')}
          />
        ),
    },
    {
      key: 'status',
      label: i18n.t('admin.integrations.logs.columns.code'),
      sortable: true,
      default: true,
      filterable: true,
      filterType: 'number',
      render: (log) =>
        log.status != null ? (
          <code className="font-mono text-xs">{log.status}</code>
        ) : (
          <span className="text-xs text-muted-foreground">{callOutcome(log)}</span>
        ),
    },
    {
      key: 'duration_ms',
      label: i18n.t('admin.integrations.logs.columns.duration'),
      sortable: false,
      default: true,
      render: (log) => (
        <span className="text-xs text-muted-foreground tabular-nums">
          {i18n.t('admin.integrations.logs.duration', { count: log.duration_ms })}
        </span>
      ),
    },
    {
      key: 'created_at',
      label: i18n.t('admin.integrations.logs.columns.time'),
      sortable: true,
      default: true,
      render: (log) => <RelativeTime iso={log.created_at} />,
    },
    {
      // A call is never changed once written, so the column every table gets
      // by default has nothing to show or filter.
      key: 'updated_at',
      label: '',
      sortable: false,
      filterable: false,
      displayable: false,
      render: () => null,
    },
  ],
})
