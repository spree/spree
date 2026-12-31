import { useMemo } from 'react'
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

  return (
    <ChartContainer config={config} className="aspect-auto h-[250px] w-full">
      <ComposedChart data={data}>
        <CartesianGrid vertical={false} />
        <XAxis
          dataKey="bucket"
          tickLine={false}
          axisLine={false}
          tickMargin={8}
          minTickGap={32}
          tickFormatter={(value: string) => formatBucket(value, false)}
        />
        <ChartTooltip
          cursor={{ fill: 'rgba(0, 0, 0, 0.04)' }}
          content={
            <ChartTooltipContent labelFormatter={(value: string) => formatBucket(value, true)} />
          }
        />
        <Bar
          dataKey="current"
          fill="var(--color-current)"
          opacity={0.8}
          activeBar={{ opacity: 1 }}
          radius={[4, 4, 0, 0]}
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
