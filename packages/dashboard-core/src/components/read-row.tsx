import type { ReactNode } from 'react'
import { useTranslation } from 'react-i18next'

/** A card's labels and values as `ReadRow`s, with a line between them as wide as the text. */
export function DetailList({ children }: { children: ReactNode }) {
  return (
    <dl className="divide-y divide-border-subtle *:py-3 *:first:pt-0 *:last:pb-0">{children}</dl>
  )
}

/**
 * One labelled value in a `DetailList`: the label on the left, the value on
 * the right, with a placeholder when unset. `stacked` puts a long free-text
 * value (notes, a reason) under its label instead, where right-aligned
 * paragraphs would be hard to read.
 */
export function ReadRow({
  label,
  children,
  stacked = false,
}: {
  label: string
  children: ReactNode
  stacked?: boolean
}) {
  const { t } = useTranslation()
  const value = children ?? (
    <span className="text-muted-foreground">{t('admin.sellers.not_provided')}</span>
  )
  if (stacked) {
    return (
      <div className="flex flex-col gap-1 text-base">
        <dt className="text-muted-foreground">{label}</dt>
        <dd className="whitespace-pre-line">{value}</dd>
      </div>
    )
  }
  return (
    <div className="flex items-start justify-between gap-3 text-base">
      <dt className="shrink-0 text-muted-foreground">{label}</dt>
      <dd className="min-w-0 text-right wrap-break-word">{value}</dd>
    </div>
  )
}
