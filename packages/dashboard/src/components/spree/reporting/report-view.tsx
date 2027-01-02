import type {
  ReportingDimensionValue,
  ReportingGrain,
  ReportingQuery,
  ReportingResult,
  ReportingRow,
  ReportingSchema,
  ReportingSchemaMetric,
} from '@spree/admin-sdk'
import {
  entityDimension,
  formatBucket,
  formatMetric,
  GrowthBadge,
  MetricTile,
  metaString,
  metricNumberForChart,
  ReportSkeleton,
  rawDimension,
  TimeSeriesChart,
} from '@spree/dashboard-core'
import {
  Card,
  CardContent,
  Empty,
  EmptyDescription,
  EmptyHeader,
  EmptyMedia,
  EmptyTitle,
  Progress,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableHeaderRow,
  TableRow,
} from '@spree/dashboard-ui'
import { ChartColumnIcon, TriangleAlertIcon } from '@spree/dashboard-ui/icons'
import { memo, useMemo } from 'react'
import { useTranslation } from 'react-i18next'
import { inferViz, queryDimension } from './report-draft'

interface ReportViewProps {
  query: ReportingQuery
  schema: ReportingSchema
  result: ReportingResult | undefined
  error?: Error | null
}

/**
 * Renders a reporting result in the visualization its query shape implies
 * (see `inferViz`). Shape-generic on purpose: any saved report — and any
 * future client of the contract — renders through it, so nothing here knows
 * metric or dimension names.
 */
export const ReportView = memo(function ReportView({
  query,
  schema,
  result,
  error,
}: ReportViewProps) {
  const { t } = useTranslation()
  const viz = inferViz(query, schema)
  const compare = query.compare === 'previous_period'
  const metrics = useMemo(() => resolveMetrics(query.metrics, schema), [query.metrics, schema])

  if (query.metrics.length === 0) {
    return (
      <Card>
        <CardContent>
          <Empty>
            <EmptyHeader>
              <EmptyMedia variant="icon">
                <ChartColumnIcon />
              </EmptyMedia>
              <EmptyTitle>{t('admin.reports.builder.no_metrics')}</EmptyTitle>
            </EmptyHeader>
          </Empty>
        </CardContent>
      </Card>
    )
  }

  if (error) {
    return (
      <Card>
        <CardContent>
          <Empty>
            <EmptyHeader>
              <EmptyMedia variant="icon">
                <TriangleAlertIcon />
              </EmptyMedia>
              <EmptyTitle>{t('admin.reports.view.error')}</EmptyTitle>
              <EmptyDescription>{error.message}</EmptyDescription>
            </EmptyHeader>
          </Empty>
        </CardContent>
      </Card>
    )
  }

  if (!result) {
    return <ReportSkeleton />
  }

  if (viz === 'stats') {
    return <StatTiles metrics={metrics} result={result} compare={compare} />
  }

  const dimension = queryDimension(query)
  if (!dimension) return null
  const dimensionLabel =
    schema.dimensions.find((d) => d.name === dimension.name)?.label ?? dimension.name

  if (result.rows.length === 0) {
    return (
      <Card>
        <CardContent>
          <Empty>
            <EmptyHeader>
              <EmptyMedia variant="icon">
                <ChartColumnIcon />
              </EmptyMedia>
              <EmptyTitle>{t('admin.reports.view.empty')}</EmptyTitle>
            </EmptyHeader>
          </Empty>
        </CardContent>
      </Card>
    )
  }

  if (viz === 'chart') {
    return (
      <div className="flex flex-col gap-6">
        <TimeSeriesChart
          metrics={metrics}
          result={result}
          dimension={dimension.name}
          grain={dimension.grain ?? 'day'}
          compare={compare}
        />
        <ResultTable
          rows={result.rows}
          totals={result.totals}
          metrics={metrics}
          dimensionLabel={dimensionLabel}
          renderLabel={(row) => (
            <BucketLabel
              value={rawDimension(row, dimension.name)}
              grain={dimension.grain ?? 'day'}
            />
          )}
          compare={compare}
        />
      </div>
    )
  }

  return (
    <ResultTable
      rows={result.rows}
      totals={result.totals}
      metrics={metrics}
      dimensionLabel={dimensionLabel}
      renderLabel={(row) => <EntityLabel row={row} dimension={dimension.name} />}
      compare={compare}
      ranked
    />
  )
})

/**
 * Metric definitions in the order asked for, falling back to a bare label for
 * one the schema does not describe (a saved report referencing a member the
 * viewer cannot read).
 */
export function resolveMetrics(names: string[], schema: ReportingSchema): ReportingSchemaMetric[] {
  const byName = new Map(schema.metrics.map((metric) => [metric.name, metric]))
  return names.map(
    (name) => byName.get(name) ?? { name, label: name, format: 'decimal', derived: false },
  )
}

function StatTiles({
  metrics,
  result,
  compare,
}: {
  metrics: ReportingSchemaMetric[]
  result: ReportingResult
  compare: boolean
}) {
  return (
    <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
      {metrics.map((metric) => (
        <Card key={metric.name}>
          <CardContent className="flex flex-col gap-1 py-5">
            <MetricTile
              metric={metric}
              total={result.totals[metric.name]}
              compare={compare}
              size="lg"
            />
          </CardContent>
        </Card>
      ))}
    </div>
  )
}

function BucketLabel({ value, grain }: { value: string; grain: ReportingGrain }) {
  const { i18n } = useTranslation()
  return <span className="tabular-nums">{formatBucket(value, grain, i18n.language, true)}</span>
}

/**
 * A hydrated dimension's name, with its email on a second line when the two
 * differ (a customer known by both). Shared with the home rankings.
 */
export function DimensionLabel({ dimension }: { dimension: ReportingDimensionValue }) {
  const email = metaString(dimension, 'email')

  return (
    <span className="min-w-0">
      <span className="block truncate font-medium">{dimension.label}</span>
      {email && email !== dimension.label && (
        <span className="block truncate text-xs text-muted-foreground">{email}</span>
      )}
    </span>
  )
}

/** Share of the largest value in the set, floored so a tiny bar stays visible. */
export function sharePercent(value: number, max: number): number {
  return max > 0 ? Math.max((value / max) * 100, 2) : 0
}

function EntityLabel({ row, dimension }: { row: ReportingRow; dimension: string }) {
  return <DimensionLabel dimension={entityDimension(row, dimension)} />
}

function ResultTable({
  rows,
  totals,
  metrics,
  dimensionLabel,
  renderLabel,
  compare,
  ranked = false,
}: {
  rows: ReportingRow[]
  totals: ReportingResult['totals']
  metrics: ReportingSchemaMetric[]
  dimensionLabel: string
  renderLabel: (row: ReportingRow) => React.ReactNode
  compare: boolean
  ranked?: boolean
}) {
  const { t, i18n } = useTranslation()
  const locale = i18n.language
  // The first metric doubles as the share bar on a ranking, like the home rankings.
  const shareMetric = ranked ? metrics[0] : undefined
  const maxShare = shareMetric
    ? Math.max(...rows.map((row) => metricNumberForChart(row.metrics[shareMetric.name]?.value)), 0)
    : 0

  return (
    <Card>
      <CardContent className="p-0">
        <Table data-testid="report-table" stickyHeader roundedBottom roundedTop>
          <TableHeader>
            <TableHeaderRow>
              {ranked && <TableHead className="w-10">#</TableHead>}
              <TableHead>{dimensionLabel}</TableHead>
              {metrics.map((metric) => (
                <TableHead key={metric.name} data-metric={metric.name} className="text-right">
                  {metric.label}
                </TableHead>
              ))}
              {compare && (
                <TableHead className="text-right">{t('admin.reports.view.change')}</TableHead>
              )}
            </TableHeaderRow>
          </TableHeader>
          <TableBody>
            {rows.map((row, index) => {
              const share = shareMetric
                ? metricNumberForChart(row.metrics[shareMetric.name]?.value)
                : 0
              return (
                <TableRow key={JSON.stringify(row.dimensions)}>
                  {ranked && (
                    <TableCell className="text-muted-foreground tabular-nums">
                      {index + 1}.
                    </TableCell>
                  )}
                  <TableCell>
                    {renderLabel(row)}
                    {maxShare > 0 && (
                      <Progress className="mt-2 max-w-xs" value={sharePercent(share, maxShare)} />
                    )}
                  </TableCell>
                  {metrics.map((metric) => (
                    <TableCell key={metric.name} className="text-right tabular-nums">
                      {formatMetric(row.metrics[metric.name], metric, locale)}
                    </TableCell>
                  ))}
                  {compare && (
                    <TableCell className="text-right">
                      <GrowthBadge growth={row.metrics[metrics[0]?.name]?.growth} />
                    </TableCell>
                  )}
                </TableRow>
              )
            })}
            <TableRow className="bg-muted/30 font-medium">
              {ranked && <TableCell />}
              <TableCell>{t('admin.reports.view.total')}</TableCell>
              {metrics.map((metric) => (
                <TableCell key={metric.name} className="text-right tabular-nums">
                  {formatMetric(totals[metric.name], metric, locale)}
                </TableCell>
              ))}
              {compare && (
                <TableCell className="text-right">
                  <GrowthBadge growth={totals[metrics[0]?.name]?.growth} />
                </TableCell>
              )}
            </TableRow>
          </TableBody>
        </Table>
      </CardContent>
    </Card>
  )
}
