import type {
  ReportingDimensionValue,
  ReportingGrain,
  ReportingMetricValue,
  ReportingRow,
  ReportingSchemaMetric,
} from '@spree/admin-sdk'

/**
 * Narrows a row's dimension value to the hydrated display payload of a
 * lookup-backed dimension. The runtime check replaces per-call-site casts.
 */
export function entityDimension(row: ReportingRow, name: string): ReportingDimensionValue {
  const value = row.dimensions[name]
  if (value === undefined) {
    // Asking a row for a dimension it was not grouped by is a caller bug, and
    // a silent empty payload hides it twice over: the row renders unnamed, and
    // every row keys off the same blank string so React stops telling them
    // apart. Say so in development rather than degrading quietly.
    if (import.meta.env.DEV) {
      console.warn(
        `[reporting] row has no "${name}" dimension; it carries: ${Object.keys(row.dimensions).join(', ') || '(none)'}`,
      )
    }
    return { id: null, label: '', meta: {} }
  }
  // A plain dimension is null for a group with no value, such as discounts
  // that carry no coupon code.
  if (value === null) return { id: null, label: '', meta: {} }
  return typeof value === 'string' ? { id: null, label: value, meta: {} } : value
}

/** Narrows a row's dimension value to a raw bucket/status string. */
export function rawDimension(row: ReportingRow, name: string): string {
  const value = row.dimensions[name]
  if (value === undefined || value === null) return ''
  return typeof value === 'string' ? value : value.label
}

/** Reads a string field out of a hydrated dimension's `meta`, if present. */
export function metaString(dimension: ReportingDimensionValue, key: string): string | undefined {
  const value = dimension.meta?.[key]
  return typeof value === 'string' ? value : undefined
}

/**
 * A metric value as a number, for plotting, bar widths and trend arrows only. Money, ratios
 * and growth arrive as decimal strings; nothing derived from this number is
 * sent anywhere or shown as a figure.
 */
export function metricNumberForChart(value: number | string | null | undefined): number {
  if (value === null || value === undefined || value === '') return 0
  const parsed = typeof value === 'number' ? value : Number(value)
  return Number.isFinite(parsed) ? parsed : 0
}

/**
 * Formats a metric figure in the admin's locale. A decimal string goes to
 * `Intl` as it is, which reads it exactly; its ES2022 typings only list numbers.
 */
export function formatMetricNumber(
  value: number | string,
  locale: string,
  options?: Intl.NumberFormatOptions,
): string {
  return new Intl.NumberFormat(locale, options).format(value as number)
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
