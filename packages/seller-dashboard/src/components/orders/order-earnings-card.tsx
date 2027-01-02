import { formatStoreDateTime, Money, RecordItem, RecordItems } from '@spree/dashboard-core'
import { Card, Section, SectionHeader, SectionTitle, StatusBadge } from '@spree/dashboard-ui'
import { BanknoteIcon } from '@spree/dashboard-ui/icons'
import type { Order } from '@spree/seller-sdk'
import { Link, useParams } from '@tanstack/react-router'
import { useTranslation } from 'react-i18next'
import { useTransfers } from '../../hooks/use-ledger'
import { useStoreTimezone } from '../../hooks/use-store-timezone'

/**
 * What this order earned the seller: the sale less the marketplace's
 * commission, credited once the goods went out, and a reversal row for
 * anything refunded since.
 *
 * Renders nothing until there is something to show — an order is not earned
 * until it is fulfilled, and an empty card on every open order would only be
 * noise.
 */
export function OrderEarningsCard({ order }: { order: Order }) {
  const { t } = useTranslation()
  const { sellerId } = useParams({ from: '/_authenticated/$sellerId' })
  const timezone = useStoreTimezone()
  const { data } = useTransfers({ order_id_eq: order.id })

  const transfers = data?.data ?? []
  if (transfers.length === 0) return null

  return (
    <Section>
      <SectionHeader>
        <SectionTitle tint="green">
          <BanknoteIcon className="size-4" />
          {t('orders.earnings.title')}
        </SectionTitle>
      </SectionHeader>
      <Card>
        <RecordItems>
          {transfers.map((transfer) => (
            <RecordItem
              key={transfer.id}
              title={t(`earnings.kinds.${transfer.kind}`, { defaultValue: transfer.kind })}
              status={
                <StatusBadge
                  status={transfer.status}
                  label={t(`earnings.statuses.${transfer.status}`, {
                    defaultValue: transfer.status,
                  })}
                />
              }
              details={[
                formatStoreDateTime(transfer.created_at, timezone),
                transfer.payout_id ? (
                  <Link
                    key="payout"
                    to="/$sellerId/payouts/$payoutId"
                    params={{ sellerId, payoutId: transfer.payout_id }}
                    className="link"
                  >
                    {t('orders.earnings.view_payout')}
                  </Link>
                ) : (
                  t('orders.earnings.not_settled')
                ),
              ]}
              amount={<Money amount={transfer.amount} currency={transfer.currency} />}
            />
          ))}
        </RecordItems>
      </Card>
    </Section>
  )
}
