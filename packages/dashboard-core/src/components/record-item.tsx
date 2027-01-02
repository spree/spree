import {
  Item,
  ItemActions,
  ItemContent,
  ItemDescription,
  ItemMedia,
  ItemTitle,
} from '@spree/dashboard-ui'
import { Children, type ReactNode } from 'react'

/** A short list of records inside a card, for a page where a table is too heavy. */
export function RecordItems({ children }: { children: ReactNode }) {
  return <ul className="divide-y divide-border-subtle">{children}</ul>
}

/** One record: its name and status, the details under them, and an amount with its actions. */
export function RecordItem({
  media,
  title,
  status,
  details,
  amount,
  actions,
}: {
  media?: ReactNode
  title: ReactNode
  /** Badges beside the title. */
  status?: ReactNode
  /** Shown on one muted line; blank ones are skipped. */
  details?: ReactNode[]
  amount?: ReactNode
  actions?: ReactNode
}) {
  const shown = Children.toArray(details)

  return (
    <li data-testid="record-item">
      <Item className="flex-nowrap items-start gap-3 rounded-none border-0 px-5 py-3.5">
        {media && <ItemMedia className="mt-0.5">{media}</ItemMedia>}
        <ItemContent className="min-w-0">
          <ItemTitle className="line-clamp-none flex w-full flex-wrap gap-x-2 gap-y-1 wrap-anywhere">
            {title}
            {status}
          </ItemTitle>
          {shown.length > 0 && (
            <ItemDescription className="flex flex-wrap gap-x-3 gap-y-0.5">
              {shown.map((detail, index) => (
                // biome-ignore lint/suspicious/noArrayIndexKey: the details of a record keep their order
                <span key={index}>{detail}</span>
              ))}
            </ItemDescription>
          )}
        </ItemContent>
        {(amount || actions) && (
          <ItemActions className="shrink-0 items-start gap-1">
            {amount && <span className="font-medium tabular-nums">{amount}</span>}
            {actions}
          </ItemActions>
        )}
      </Item>
    </li>
  )
}
