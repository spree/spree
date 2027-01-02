import type { ReactNode } from 'react'

/** Labels and their values, one to a line, filling a card whose content has no padding. */
export function DetailList({ children }: { children: ReactNode }) {
  return <dl className="divide-inset">{children}</dl>
}

export function DetailRow({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div className="flex items-start justify-between gap-4 px-5 py-3 text-base">
      <dt className="text-muted-foreground">{label}</dt>
      <dd className="max-w-full text-right">{children}</dd>
    </div>
  )
}
