import { type ComponentType, useState } from 'react'
import { Button } from '../ui/button'
import { Card, CardContent, CardHeader, CardTitle } from '../ui/card'
import { PlusIcon } from './icons'

/** Lets a card that is only shown on demand open for editing and say when it closed. */
export interface OnDemandCardProps {
  initialEditing?: boolean
  /** Editing began, so the card has to stay until it closes, whatever a refetch brings. */
  onOpen?: () => void
  onClose?: () => void
}

export interface OnDemandCard<TOrder> {
  key: string
  /** What the button that adds it says. */
  label: string
  Card: ComponentType<{ order: TOrder } & OnDemandCardProps>
  isPresent: (order: TOrder) => boolean
}

/**
 * The optional parts of an order, such as its notes. Each has a card once it
 * holds something; the rest are offered together in one card.
 */
export function OnDemandCards<TOrder>({
  order,
  title,
  cards,
}: {
  order: TOrder
  /** The heading over the ones that can still be added. */
  title: string
  cards: OnDemandCard<TOrder>[]
}) {
  // The ones being edited, which keep their card even while the order has none.
  const [editing, setEditing] = useState<string[]>([])
  const open = (key: string) => setEditing((keys) => [...keys, key])

  const shown = cards.filter((card) => card.isPresent(order) || editing.includes(card.key))
  const offered = cards.filter((card) => !shown.includes(card))

  return (
    <>
      {shown.map(({ key, Card: ShownCard }) => (
        <ShownCard
          key={key}
          order={order}
          initialEditing={editing.includes(key)}
          onOpen={() => open(key)}
          onClose={() => setEditing((keys) => keys.filter((other) => other !== key))}
        />
      ))}
      {offered.length > 0 && (
        <Card>
          <CardHeader>
            <CardTitle>{title}</CardTitle>
          </CardHeader>
          <CardContent>
            <div className="-ml-2 flex flex-col items-start gap-1">
              {offered.map(({ key, label }) => (
                <Button key={key} type="button" variant="ghost" size="sm" onClick={() => open(key)}>
                  <PlusIcon className="size-4" />
                  {label}
                </Button>
              ))}
            </div>
          </CardContent>
        </Card>
      )}
    </>
  )
}
