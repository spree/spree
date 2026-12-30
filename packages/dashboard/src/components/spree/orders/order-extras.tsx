import type { Order } from '@spree/admin-sdk'
import { Button, Card, CardContent, CardHeader, CardTitle } from '@spree/dashboard-ui'
import { PlusIcon } from '@spree/dashboard-ui/icons'
import { type ComponentType, useState } from 'react'
import { useTranslation } from 'react-i18next'
import {
  InternalNoteCard,
  type OnDemandCardProps,
  SpecialInstructionsCard,
  TagsCard,
} from './order-notes-cards'

const EXTRAS: {
  key: 'internal_note' | 'tags' | 'customer_note'
  Card: ComponentType<{ order: Order } & OnDemandCardProps>
  isPresent: (order: Order) => boolean
}[] = [
  {
    key: 'customer_note',
    Card: SpecialInstructionsCard,
    isPresent: (order) => !!order.customer_note,
  },
  {
    key: 'internal_note',
    Card: InternalNoteCard,
    isPresent: (order) => !!order.internal_note_html,
  },
  { key: 'tags', Card: TagsCard, isPresent: (order) => !!order.tags?.length },
]

/**
 * The optional parts of an order. Notes and tags have a card once they hold
 * something; the rest are offered in one card. The purchase order is offered
 * here too, but shown in the customer card.
 */
export function OrderExtras({
  order,
  onAddPurchaseOrder,
}: {
  order: Order
  /** Omitted once the order has a purchase order. */
  onAddPurchaseOrder?: () => void
}) {
  const { t } = useTranslation()
  // The ones being edited, which keep their card even while the order has none.
  const [editing, setEditing] = useState<string[]>([])

  const open = (key: string) => setEditing((keys) => [...keys, key])

  const shown = EXTRAS.filter((extra) => extra.isPresent(order) || editing.includes(extra.key))
  const offered = EXTRAS.filter((extra) => !shown.includes(extra)).map(({ key }) => ({
    key: key as string,
    add: () => open(key),
  }))
  if (onAddPurchaseOrder) offered.push({ key: 'purchase_order', add: onAddPurchaseOrder })

  return (
    <>
      {shown.map(({ key, Card: ExtraCard }) => (
        <ExtraCard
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
            <CardTitle>{t('admin.orders.detail.extras.title')}</CardTitle>
          </CardHeader>
          <CardContent>
            <div className="-ml-2 flex flex-col items-start gap-1">
              {offered.map(({ key, add }) => (
                <Button key={key} type="button" variant="ghost" size="sm" onClick={add}>
                  <PlusIcon className="size-4" />
                  {t(`admin.orders.detail.extras.${key}`)}
                </Button>
              ))}
            </div>
          </CardContent>
        </Card>
      )}
    </>
  )
}
