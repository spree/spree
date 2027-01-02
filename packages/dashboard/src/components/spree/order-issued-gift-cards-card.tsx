import type { GiftCard, Order } from '@spree/admin-sdk'
import { Money, RecordItem, RecordItems, useStore } from '@spree/dashboard-core'
import { Card, Section, SectionHeader, SectionTitle, StatusBadge } from '@spree/dashboard-ui'
import { GiftIcon } from '@spree/dashboard-ui/icons'
import { Link } from '@tanstack/react-router'
import { format, parseISO } from 'date-fns'
import { useTranslation } from 'react-i18next'
import { translatedLabel } from '../../lib/translated-label'

interface IssuedRow {
  giftCard: GiftCard
  recipient: string
}

/**
 * The gift cards the order bought, one per unit, with who each went to.
 * Codes stay masked here as on every order view; the gift card page shows
 * the card in full to staff who may read it.
 */
export function OrderIssuedGiftCardsCard({ order }: { order: Order }) {
  const { t } = useTranslation()
  const { storeId } = useStore()

  const rows: IssuedRow[] = (order.items ?? []).flatMap((item) =>
    (item.gift_cards ?? []).map((giftCard) => ({
      giftCard,
      recipient: item.recipient?.email ?? order.email ?? '',
    })),
  )

  if (rows.length === 0) return null

  return (
    <Section>
      <SectionHeader>
        <SectionTitle tint="pink">
          <GiftIcon className="size-4" />
          {t('admin.orders.detail.issued_gift_cards.title')}
        </SectionTitle>
      </SectionHeader>
      <Card>
        <RecordItems>
          {rows.map(({ giftCard, recipient }) => (
            <RecordItem
              key={giftCard.id}
              title={
                <Link
                  to="/$storeId/loyalty/gift-cards"
                  params={{ storeId }}
                  search={{ edit: giftCard.id } as never}
                  className="font-medium transition-colors hover:text-link"
                >
                  {giftCard.code}
                </Link>
              }
              status={
                <StatusBadge
                  status={giftCard.status}
                  label={translatedLabel('admin.gift_cards.statuses', giftCard.status)}
                />
              }
              details={[
                recipient,
                // A calendar date with no time or zone, so it is shown as written.
                giftCard.expires_at
                  ? `${t('admin.orders.detail.issued_gift_cards.columns.expires')}: ${format(parseISO(giftCard.expires_at), 'PP')}`
                  : t('admin.orders.detail.issued_gift_cards.never_expires'),
              ]}
              amount={<Money amount={giftCard.amount} currency={giftCard.currency} />}
            />
          ))}
        </RecordItems>
      </Card>
    </Section>
  )
}
