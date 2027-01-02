import { useId, useMemo } from 'react'
import { Bar, CartesianGrid, ComposedChart, Line, XAxis } from 'recharts'
import { type ChartConfig, ChartContainer, ChartTooltip, ChartTooltipContent } from '../ui/chart'

export interface TrendChartPoint {
  /** The bucket's raw value, given to `formatBucket`. */
  bucket: string
  current: number
  previous: number
}

/** One figure over time as bars, with an earlier period as a dashed line behind it. */
export function TrendChart({
  data,
  currentLabel,
  previousLabel,
  formatBucket,
}: {
  data: TrendChartPoint[]
  currentLabel: string
  /** Leave out to draw no earlier period. */
  previousLabel?: string
  /** `long` is for the tooltip, which has room for the year. */
  formatBucket: (bucket: string, long: boolean) => string
}) {
  const config: ChartConfig = useMemo(
    () => ({
      current: { label: currentLabel, color: 'var(--chart-2)' },
      previous: { label: previousLabel ?? '', color: 'var(--muted-foreground)' },
    }),
    [currentLabel, previousLabel],
  )

  const gradientId = useId()

  return (
    <ChartContainer config={config} className="aspect-auto h-[250px] w-full">
      <ComposedChart data={data}>
        <defs>
          <linearGradient id={gradientId} x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stopColor="var(--color-current)" stopOpacity={0.8} />
            <stop offset="100%" stopColor="var(--color-current)" stopOpacity={0.35} />
          </linearGradient>
        </defs>
        <CartesianGrid vertical={false} />
        <XAxis
          dataKey="bucket"
          tickLine={false}
          axisLine={false}
          tick={{ fill: 'var(--muted-foreground)' }}
          tickMargin={8}
          minTickGap={32}
          tickFormatter={(value: string) => formatBucket(value, false)}
        />
        <ChartTooltip
          cursor={{ fill: 'var(--accent)', fillOpacity: 0.6 }}
          content={
            <ChartTooltipContent labelFormatter={(value: string) => formatBucket(value, true)} />
          }
        />
        <Bar
          dataKey="current"
          fill={`url(#${gradientId})`}
          activeBar={{ fill: 'var(--color-current)' }}
          maxBarSize={36}
          radius={[8, 8, 3, 3]}
        />
        {previousLabel && (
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
  )
}
