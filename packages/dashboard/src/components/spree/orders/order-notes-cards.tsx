import type { Order } from '@spree/admin-sdk'
import { adminClient, TagCombobox } from '@spree/dashboard-core'
import {
  Button,
  Card,
  CardAction,
  CardContent,
  CardHeader,
  CardTitle,
  NoteCard,
  type OnDemandCardProps,
  TagList,
} from '@spree/dashboard-ui'
import { PencilIcon } from '@spree/dashboard-ui/icons'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useOrderMutation } from '../../../hooks/use-order'

/** The buyer's note on a purchase; `readOnly` on the cart page. */
export function SpecialInstructionsCard({
  order,
  ...props
}: {
  order: Pick<Order, 'id' | 'customer_note'>
  readOnly?: boolean
} & OnDemandCardProps) {
  const { t } = useTranslation()
  const mutation = useOrderMutation(order.id, (params: { customer_note: string }) =>
    adminClient.orders.update(order.id, params),
  )

  return (
    <NoteCard
      {...props}
      title={t('admin.orders.detail.section_customer_note')}
      value={order.customer_note ?? ''}
      pending={mutation.isPending}
      onSave={(note, saved) => mutation.mutate({ customer_note: note }, { onSuccess: saved })}
    />
  )
}

export function TagsCard({
  order,
  initialEditing = false,
  onOpen,
  onClose,
}: { order: Order } & OnDemandCardProps) {
  const { t } = useTranslation()
  const orderId = order.id
  const [editing, setEditing] = useState(initialEditing)
  const close = () => {
    setEditing(false)
    onClose?.()
  }
  const [tags, setTags] = useState<string[]>(order.tags ?? [])

  const mutation = useOrderMutation(orderId, (params: { tags: string[] }) =>
    adminClient.orders.update(orderId, params),
  )

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.pages.customers.detail.section_tags')}</CardTitle>
        <CardAction>
          <Button
            variant="ghost"
            size="icon-sm"
            onClick={() => {
              setTags(order.tags ?? [])
              if (editing) {
                close()
              } else {
                setEditing(true)
                onOpen?.()
              }
            }}
            aria-label={t('admin.actions.edit')}
          >
            <PencilIcon className="size-4" />
          </Button>
        </CardAction>
      </CardHeader>
      <CardContent>
        {editing ? (
          <div className="flex flex-col gap-3">
            <TagCombobox taggableType="order" value={tags} onChange={setTags} />
            <div className="flex justify-end gap-2">
              <Button type="button" variant="outline" size="sm" onClick={close}>
                {t('admin.actions.cancel')}
              </Button>
              <Button
                type="button"
                size="sm"
                disabled={mutation.isPending}
                onClick={() => mutation.mutate({ tags }, { onSuccess: close })}
              >
                {mutation.isPending ? t('admin.actions.saving') : t('admin.actions.save')}
              </Button>
            </div>
          </div>
        ) : order.tags?.length ? (
          <TagList tags={order.tags} max={order.tags.length} />
        ) : (
          <p className="text-base text-muted-foreground">{t('admin.common.none')}</p>
        )}
      </CardContent>
    </Card>
  )
}

export function InternalNoteCard({ order, ...props }: { order: Order } & OnDemandCardProps) {
  const { t } = useTranslation()
  const mutation = useOrderMutation(order.id, (params: { internal_note: string }) =>
    adminClient.orders.update(order.id, params),
  )

  return (
    <NoteCard
      {...props}
      richText
      title={t('admin.orders.detail.section_internal_note')}
      value={order.internal_note_html ?? ''}
      pending={mutation.isPending}
      onSave={(note, saved) => mutation.mutate({ internal_note: note }, { onSuccess: saved })}
    />
  )
}
