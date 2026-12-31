import type {
  ReportingGrain,
  ReportingMetricValue,
  ReportingResult,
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
  Skeleton,
} from '@spree/dashboard-ui'
import { useMemo, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { Bar, CartesianGrid, ComposedChart, Line, XAxis } from 'recharts'
import { formatBucket, formatMetric, metricNumberForChart, rawDimension } from '../lib/reporting'
import { GrowthBadge } from './growth-badge'

/** Label, formatted total and (when comparing) the period-over-period delta. */
export function MetricTile({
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
      {/* The badge drops under the figure in a narrow tile, so the figure is
          never the part that gets cut. */}
      <span className="flex min-w-0 flex-wrap items-center gap-x-2 gap-y-1">
        <span
          className={cn(
            'truncate font-bold leading-none tabular-nums',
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

/**
 * Figures over time: one tile per metric with its change against the period
 * before, and a chart of whichever tile is selected.
 */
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
  const sparse = chartData.filter((point) => point.current > 0).length <= 1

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
        {metrics.map((metric) => (
          <button
            key={metric.name}
            type="button"
            aria-pressed={active.name === metric.name}
            onClick={() => setActiveName(metric.name)}
            className={cn(
              // `min-w-0`: a grid item defaults to `min-width: auto`, which
              // refuses to shrink below its content and defeats the truncation
              // on the label and figure inside.
              'relative flex min-w-0 flex-col justify-start gap-1 border-border-subtle border-l px-6 py-4 text-left first:border-l-0',
              active.name === metric.name ? 'bg-muted/50' : 'hover:bg-muted/25',
            )}
          >
            <MetricTile metric={metric} total={result.totals[metric.name]} compare={compare} />
            {active.name === metric.name && (
              <span className="absolute inset-x-0 bottom-0 h-0.5 bg-blue-500" />
            )}
          </button>
        ))}
      </CardHeader>
      <CardContent className="relative px-2 pt-4 sm:px-6 sm:pt-6">
        {sparse && (
          <p className="pointer-events-none absolute inset-x-0 top-1/3 z-10 mx-auto w-fit rounded-md border bg-card px-3 py-1.5 text-base text-muted-foreground shadow-xs">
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
            <span className="inline-flex items-center gap-1.5">
              <span className="size-2.5 rounded-[2px]" style={{ background: 'var(--chart-2)' }} />
              {t('admin.pages.home.legend.current')}
            </span>
            <span className="inline-flex items-center gap-1.5">
              <span
                className="h-0 w-4 border-t-2 border-dashed"
                style={{ borderColor: 'var(--muted-foreground)' }}
              />
              {t('admin.pages.home.legend.previous')}
            </span>
          </div>
        )}
      </CardContent>
    </Card>
  )
}

/** Holds the chart's place while its figures load. */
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
