import type { Order } from '@spree/admin-sdk'
import { OnDemandCards } from '@spree/dashboard-ui'
import { useTranslation } from 'react-i18next'
import { InternalNoteCard, SpecialInstructionsCard, TagsCard } from './order-notes-cards'

/** The notes and tags of an order: a card for each it has, and one that adds the rest. */
export function OrderExtras({ order }: { order: Order }) {
  const { t } = useTranslation()

  return (
    <OnDemandCards
      order={order}
      title={t('admin.orders.detail.extras.title')}
      cards={[
        {
          key: 'customer_note',
          label: t('admin.orders.detail.extras.customer_note'),
          Card: SpecialInstructionsCard,
          isPresent: (order) => !!order.customer_note,
        },
        {
          key: 'internal_note',
          label: t('admin.orders.detail.extras.internal_note'),
          Card: InternalNoteCard,
          isPresent: (order) => !!order.internal_note_html,
        },
        {
          key: 'tags',
          label: t('admin.orders.detail.extras.tags'),
          Card: TagsCard,
          isPresent: (order) => !!order.tags?.length,
        },
      ]}
    />
  )
}
