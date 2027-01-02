import type { ReactNode } from 'react'
import { CardContent } from '../ui/card'

/** The body of a card made of several short parts, such as who an order is for and where it goes. */
export function CardSections({ children }: { children: ReactNode }) {
  return (
    <CardContent className="flex flex-col divide-y divide-border-subtle text-base [&>section]:py-3 [&>section:first-child]:pt-0 [&>section:last-child]:pb-0">
      {children}
    </CardContent>
  )
}

/** One part of the card: its own small heading, and an action beside it. */
export function CardSection({
  title,
  action,
  children,
}: {
  title?: string
  action?: ReactNode
  children: ReactNode
}) {
  return (
    <section className="flex flex-col gap-1">
      {title && (
        <div className="flex items-center justify-between gap-2">
          <h3 className="font-medium text-base">{title}</h3>
          {/* Keeps the heading as tall as one without a button. */}
          {action && <div className="-my-1.5">{action}</div>}
        </div>
      )}
      {children}
    </section>
  )
}
