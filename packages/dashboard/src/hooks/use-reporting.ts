import type { ReportingQuery, ReportingResult, ReportingSchema } from '@spree/admin-sdk'
import { adminClient, useResourceKey } from '@spree/dashboard-core'
import { useQuery } from '@tanstack/react-query'

/**
 * Runs a semantic reporting query (`POST /reporting/query`). The query object
 * itself is part of the store-scoped cache key, so callers just describe what
 * they want; identical queries share one request. Results stay fresh for 5
 * minutes and the previous result is kept while a changed query refetches (no
 * flicker when the merchant moves the date range or channel).
 */
export function useReportingQuery(query: ReportingQuery, options: { enabled?: boolean } = {}) {
  return useQuery<ReportingResult>({
    queryKey: useResourceKey('reporting', 'query', query),
    queryFn: () => adminClient.reporting.query(query),
    staleTime: 5 * 60 * 1000,
    placeholderData: (previousData) => previousData,
    enabled: options.enabled ?? true,
  })
}

/**
 * The permission-filtered reporting vocabulary (`GET /reporting/schema`):
 * metrics, dimensions (with compatible metrics, filter ops and enumerated
 * values) and time-range presets. Drives the report builder so the UI never
 * hardcodes what the server can compute.
 */
export function useReportingSchema() {
  return useQuery<ReportingSchema>({
    queryKey: useResourceKey('reporting', 'schema'),
    queryFn: () => adminClient.reporting.schema(),
    staleTime: 30 * 60 * 1000,
  })
}
