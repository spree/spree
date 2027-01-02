import type { ReportingQuery, ReportingResult, ReportingSchema } from '@spree/admin-sdk'
import { ReportBuilder } from './report-builder'
import type { ReportDraft } from './report-draft'
import { ReportView } from './report-view'

interface ReportWorkspaceProps {
  draft: ReportDraft
  onChange: (draft: ReportDraft) => void
  schema: ReportingSchema
  query: ReportingQuery
  result: ReportingResult | undefined
  error?: Error | null
  /** Shown between the controls and the report. */
  notice?: string
}

/** Controls above a live report — the layout both the new and the saved report pages share. */
export function ReportWorkspace({
  draft,
  onChange,
  schema,
  query,
  result,
  error,
  notice,
}: ReportWorkspaceProps) {
  return (
    <div className="flex flex-col gap-4">
      <ReportBuilder draft={draft} onChange={onChange} schema={schema} />
      {notice && <p className="text-base text-muted-foreground">{notice}</p>}
      <ReportView query={query} schema={schema} result={result} error={error} />
    </div>
  )
}
