import type { Order } from '@spree/admin-sdk'
import {
  formatStoreDateTime,
  Money,
  RecordItem,
  RecordItems,
  useStore,
} from '@spree/dashboard-core'
import { Card, Section, SectionHeader, SectionTitle, StatusBadge } from '@spree/dashboard-ui'
import { BanknoteIcon } from '@spree/dashboard-ui/icons'
import { Link } from '@tanstack/react-router'
import { useTranslation } from 'react-i18next'
import { useSellerTransfers } from '../../../hooks/use-seller-ledger'

/**
 * What this order earned its seller, and what a refund has taken back.
 *
 * Renders nothing on an order with no ledger rows — a first-party order has
 * none by definition, and a seller's order has none until it is fulfilled.
 */
export function SellerTransfersCard({ order }: { order: Order }) {
  const { t } = useTranslation()
  // Every admin reads the same instant the same way, whatever their browser
  // is set to — the store's timezone is what an order's dates mean.
  const { timezone } = useStore()
  const { data } = useSellerTransfers({ order_id_eq: order.id })

  const transfers = data?.data ?? []
  if (transfers.length === 0) return null

  return (
    <Section>
      <SectionHeader>
        <SectionTitle tint="green">
          <BanknoteIcon className="size-4" />
          {t('admin.payouts.order_card.title')}
        </SectionTitle>
      </SectionHeader>
      <Card>
        <RecordItems>
          {transfers.map((transfer) => (
            <RecordItem
              key={transfer.id}
              title={t(`admin.payouts.kinds.${transfer.kind}`, { defaultValue: transfer.kind })}
              status={
                <StatusBadge
                  status={transfer.status}
                  label={t(`admin.payouts.statuses.${transfer.status}`, {
                    defaultValue: transfer.status,
                  })}
                />
              }
              details={[
                formatStoreDateTime(transfer.created_at, timezone),
                transfer.payout_id ? (
                  <Link
                    key="payout"
                    to={'/$storeId/sellers/payouts/$payoutId' as string}
                    params={{ payoutId: transfer.payout_id }}
                    className="link"
                  >
                    {t('admin.payouts.order_card.view_payout')}
                  </Link>
                ) : (
                  t('admin.payouts.order_card.not_settled')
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
