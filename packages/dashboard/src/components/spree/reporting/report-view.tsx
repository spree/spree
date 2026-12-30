import type {
  ReportingDimensionValue,
  ReportingGrain,
  ReportingMetricValue,
  ReportingQuery,
  ReportingResult,
  ReportingRow,
  ReportingSchema,
  ReportingSchemaMetric,
} from '@spree/admin-sdk'
import {
  Card,
  CardContent,
  CardHeader,
  type ChartConfig,
  ChartContainer,
  ChartTooltip,
  ChartTooltipContent,
  cn,
  Empty,
  EmptyDescription,
  EmptyHeader,
  EmptyMedia,
  EmptyTitle,
  Progress,
  Skeleton,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableHeaderRow,
  TableRow,
} from '@spree/dashboard-ui'
import { ChartColumnIcon, TriangleAlertIcon } from '@spree/dashboard-ui/icons'
import { memo, useMemo, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { Bar, CartesianGrid, ComposedChart, Line, XAxis } from 'recharts'
import { entityDimension, metaString, rawDimension } from '../../../hooks/use-reporting'
import { GrowthBadge } from './growth-badge'
import { formatMetricNumber, metricNumberForChart } from './metric-numbers'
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

/** Formatted metric value: the server's money display when present, else a locale number. */
export function formatMetric(
  value: ReportingMetricValue | undefined,
  metric: ReportingSchemaMetric,
  locale: string,
): string {
  // A metric that only means something per group (a lifetime figure) reports
  // a null total rather than a misleading store-wide one.
  if (!value || value.value == null) return '—'
  if (value.display) return value.display
  const formatted = formatMetricNumber(value.value, locale, {
    maximumFractionDigits: metric.format === 'integer' ? 0 : 2,
  })
  // The server sends the number a merchant reads (42.5), so only the sign is missing.
  return metric.format === 'percent' ? `${formatted}%` : formatted
}

/** Label, formatted total and (when comparing) the period-over-period delta. */
function MetricTile({
  metric,
  total,
  compare,
  size = 'md',
}: {
  metric: ReportingSchemaMetric
  total: ReportingMetricValue | undefined
  compare: boolean
  size?: 'md' | 'lg'
}) {
  const { i18n } = useTranslation()
  return (
    <>
      {/* One line, always. A label that wraps makes its tile taller than the
          ones beside it, so a row of tiles stops sharing a baseline — and
          `title` keeps the full text reachable on the narrow widths where a
          long label is the one that gets cut. */}
      <span className="truncate text-xs text-muted-foreground" title={metric.label}>
        {metric.label}
      </span>
      {/* `min-w-0` so the figure can shrink rather than pushing the badge out
          of the tile and over its neighbour. */}
      <span className="flex min-w-0 items-center gap-2">
        <span
          className={cn(
            'truncate font-semibold leading-none tabular-nums',
            size === 'lg' ? 'text-2xl' : 'text-lg',
          )}
        >
          {formatMetric(total, metric, i18n.language)}
        </span>
        {compare && (
          <span className="shrink-0">
            <GrowthBadge growth={total?.growth} />
          </span>
        )}
      </span>
    </>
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

const BUCKET_FORMATS: Record<ReportingGrain, Intl.DateTimeFormatOptions> = {
  hour: { hour: 'numeric' },
  day: { month: 'short', day: 'numeric' },
  week: { month: 'short', day: 'numeric' },
  month: { month: 'short', year: 'numeric' },
}

export function formatBucket(value: string, grain: ReportingGrain, locale: string, long = false) {
  // Buckets arrive as store-local wall-clock times — a date (`yyyy-MM-dd`) or
  // a datetime (`yyyy-MM-dd HH:00:00`). Both are read as UTC so the label
  // shows what the merchant's clock said, whatever zone the browser is in.
  const normalized = value.length === 10 ? `${value}T00:00:00Z` : `${value.replace(' ', 'T')}Z`
  const date = new Date(normalized)
  if (Number.isNaN(date.getTime())) return value
  const options: Intl.DateTimeFormatOptions = {
    ...BUCKET_FORMATS[grain],
    ...(long && grain !== 'month' ? { year: 'numeric' } : {}),
    // An hour bucket needs its date alongside the time to be readable on its
    // own (a tooltip, a table row), but not on a dense axis.
    ...(grain === 'hour' && long ? { month: 'short', day: 'numeric' } : {}),
    timeZone: 'UTC',
  }
  return grain === 'hour'
    ? date.toLocaleString(locale, options)
    : date.toLocaleDateString(locale, options)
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

export function TimeSeriesChart({
  metrics,
  result,
  dimension,
  grain,
  compare,
}: {
  metrics: ReportingSchemaMetric[]
  result: ReportingResult
  dimension: string
  grain: ReportingGrain
  compare: boolean
}) {
  const { t, i18n } = useTranslation()
  const locale = i18n.language
  const [activeName, setActiveName] = useState(metrics[0]?.name)
  const active = metrics.find((metric) => metric.name === activeName) ?? metrics[0]

  // Recharts re-renders the whole chart on a new `data` identity, so both are
  // rebuilt only when the rows or the selected metric change.
  const chartData = useMemo(
    () =>
      result.rows.map((row) => ({
        bucket: rawDimension(row, dimension),
        current: metricNumberForChart(row.metrics[active.name]?.value),
        previous: metricNumberForChart(row.metrics[active.name]?.previous),
      })),
    [result.rows, dimension, active.name],
  )

  const chartConfig: ChartConfig = useMemo(
    () => ({
      current: { label: active.label, color: 'var(--chart-2)' },
      previous: { label: t('admin.pages.home.legend.previous'), color: 'var(--muted-foreground)' },
    }),
    [active.label, t],
  )

  const columns = Math.min(metrics.length, 5)
  // One bar on an empty axis reads as a broken chart, not a new store.
  const sparse = chartData.filter((point) => point.current !== 0).length <= 1
  // With no figure on a second day, in either period, there is nothing to draw.
  // A figure can be negative: stock adjusted down, refunds above payments.
  const hasTrend = metrics.some(({ name }) =>
    (['value', 'previous'] as const).some(
      (period) =>
        result.rows.filter((row) => metricNumberForChart(row.metrics[name]?.[period]) !== 0)
          .length > 1,
    ),
  )

  return (
    <Card>
      {/* Five equal columns only once there is room for them. Forced at phone
          width each tile is about seventy pixels wide, which breaks "Average
          order value" across three lines and pushes the figure out of the
          tile — so below `sm` the strip scrolls sideways at a legible width
          instead. */}
      <CardHeader
        className="mx-0 grid h-auto auto-cols-[minmax(9rem,1fr)] grid-flow-col gap-0 overflow-x-auto border-border-subtle border-b p-0 [scrollbar-width:none] [&::-webkit-scrollbar]:hidden"
        style={{
          // Applied at every width; below `sm` the auto-column minimum above
          // wins and the strip overflows into a scroll instead of squeezing.
          gridTemplateColumns: columns > 0 ? `repeat(${columns}, minmax(9rem, 1fr))` : undefined,
        }}
      >
        {metrics.map((metric) => {
          // `min-w-0`: a grid item defaults to `min-width: auto`, which
          // refuses to shrink below its content and defeats the truncation
          // on the label and figure inside.
          const tileClass =
            'relative flex min-w-0 flex-col justify-center gap-1 border-border-subtle border-l px-4 py-4 text-left first:border-l-0'
          const tile = (
            <MetricTile metric={metric} total={result.totals[metric.name]} compare={compare} />
          )
          if (!hasTrend) {
            return (
              <div key={metric.name} className={tileClass}>
                {tile}
              </div>
            )
          }
          return (
            <button
              key={metric.name}
              type="button"
              onClick={() => setActiveName(metric.name)}
              className={cn(
                tileClass,
                active.name === metric.name ? 'bg-muted/50' : 'hover:bg-muted/25',
              )}
            >
              {tile}
              {active.name === metric.name && (
                <span className="absolute inset-x-0 bottom-0 h-0.5 bg-blue-500" />
              )}
            </button>
          )
        })}
      </CardHeader>
      {hasTrend ? (
        <CardContent className="relative px-2 pt-4 sm:px-6 sm:pt-6">
          {sparse && (
            <p className="pointer-events-none absolute inset-x-0 top-1/3 z-10 mx-auto w-fit rounded-md border bg-card px-3 py-2 text-base text-muted-foreground shadow-xs">
              {t('admin.pages.home.chart_sparse')}
            </p>
          )}
          <ChartContainer config={chartConfig} className="aspect-auto h-[250px] w-full">
            <ComposedChart data={chartData}>
              <CartesianGrid vertical={false} />
              <XAxis
                dataKey="bucket"
                tickLine={false}
                axisLine={false}
                tickMargin={8}
                minTickGap={32}
                tickFormatter={(value: string) => formatBucket(value, grain, locale)}
              />
              <ChartTooltip
                cursor={{ fill: 'rgba(0, 0, 0, 0.04)' }}
                content={
                  <ChartTooltipContent
                    labelFormatter={(value: string) => formatBucket(value, grain, locale, true)}
                  />
                }
              />
              <Bar
                dataKey="current"
                fill="var(--color-current)"
                opacity={0.8}
                activeBar={{ opacity: 1 }}
                radius={[4, 4, 0, 0]}
              />
              {compare && (
                <Line
                  dataKey="previous"
                  stroke="var(--color-previous)"
                  strokeWidth={2}
                  strokeDasharray="4 4"
                  strokeOpacity={0.7}
                  dot={false}
                  type="monotone"
                />
              )}
            </ComposedChart>
          </ChartContainer>
          {compare && (
            <div className="flex items-center justify-center gap-6 pb-2 pt-3 text-xs text-muted-foreground">
              <span className="inline-flex items-center gap-2">
                <span className="size-2.5 rounded-[2px]" style={{ background: 'var(--chart-2)' }} />
                {t('admin.pages.home.legend.current')}
              </span>
              <span className="inline-flex items-center gap-2">
                <span
                  className="h-0 w-4 border-t-2 border-dashed"
                  style={{ borderColor: 'var(--muted-foreground)' }}
                />
                {t('admin.pages.home.legend.previous')}
              </span>
            </div>
          )}
        </CardContent>
      ) : (
        <CardContent className="py-4">
          <p className="text-base text-muted-foreground">{t('admin.pages.home.chart_sparse')}</p>
        </CardContent>
      )}
    </Card>
  )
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
                    {shareMetric && (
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

export function ReportSkeleton() {
  return (
    <Card>
      <CardHeader className="mx-0 grid h-auto grid-cols-2 gap-0 border-border-subtle border-b p-0 sm:grid-cols-4">
        {['a', 'b', 'c', 'd'].map((key) => (
          <div
            key={key}
            className="flex flex-col gap-2 px-6 py-4 border-border-subtle sm:border-l sm:first:border-l-0"
          >
            <Skeleton className="h-3 w-20" />
            <Skeleton className="h-7 w-28" />
          </div>
        ))}
      </CardHeader>
      <CardContent className="px-2 pt-4 sm:px-6 sm:pt-6">
        <Skeleton className="h-[250px] w-full" />
      </CardContent>
    </Card>
  )
}
