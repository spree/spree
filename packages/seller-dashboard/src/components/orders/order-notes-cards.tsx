import { NoteCard, type OnDemandCardProps, OnDemandCards } from '@spree/dashboard-ui'
import type { Order } from '@spree/seller-sdk'
import { useTranslation } from 'react-i18next'
import { useUpdateOrderNotes } from '../../hooks/use-order'

/** What the buyer asked for when they placed the order. */
function SpecialInstructionsCard({ order, ...props }: { order: Order } & OnDemandCardProps) {
  const { t } = useTranslation()
  const mutation = useUpdateOrderNotes(order.id)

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

/**
 * The seller's own working note.
 *
 * A marketplace basket splits into one order per seller, so this note is
 * theirs alone rather than the operator's note about the whole sale.
 */
function InternalNoteCard({ order, ...props }: { order: Order } & OnDemandCardProps) {
  const { t } = useTranslation()
  const mutation = useUpdateOrderNotes(order.id)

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

/** The notes of an order: a card for each it has, and one that adds the rest. */
export function OrderExtras({ order }: { order: Order }) {
  const { t } = useTranslation()

  return (
    <OnDemandCards
      order={order}
      title={t('orders.extras.title')}
      cards={[
        {
          key: 'customer_note',
          label: t('orders.extras.customer_note'),
          Card: SpecialInstructionsCard,
          isPresent: (order) => !!order.customer_note,
        },
        {
          key: 'internal_note',
          label: t('orders.extras.internal_note'),
          Card: InternalNoteCard,
          isPresent: (order) => !!order.internal_note_html,
        },
      ]}
    />
  )
}
