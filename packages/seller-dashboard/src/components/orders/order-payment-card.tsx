import { isZeroMoney } from '@spree/core'
import {
  formatMoney,
  OrderTotalsRows,
  RecordItem,
  RecordItems,
  useMoneyLocale,
} from '@spree/dashboard-core'
import { Card, Section, SectionHeader, SectionTitle } from '@spree/dashboard-ui'
import { CreditCardIcon } from '@spree/dashboard-ui/icons'
import type { Order } from '@spree/seller-sdk'
import { useTranslation } from 'react-i18next'

/**
 * What the buyer paid for this order, with its totals in the same card.
 *
 * On a marketplace the customer pays once for a basket that may span several
 * sellers, so what this order has is a share of that payment rather than a
 * payment of its own — the shares are what is listed. How the buyer paid, and
 * to which gateway, is the marketplace's business and is not here.
 *
 * An order placed with this seller alone does not split, so it has no shares
 * and only the totals are shown.
 */
export function OrderPaymentCard({ order }: { order: Order }) {
  const { t } = useTranslation()
  const locale = useMoneyLocale()
  const splits = order.payment_splits ?? []

  return (
    <Section>
      <SectionHeader>
        <SectionTitle tint="green">
          <CreditCardIcon className="size-4" />
          {t('orders.payment.title')}
        </SectionTitle>
      </SectionHeader>
      {splits.length > 0 && (
        <p className="text-base text-muted-foreground">{t('orders.payment.share_help')}</p>
      )}
      <Card>
        {splits.length > 0 && (
          <div className="border-b border-border-subtle">
            <RecordItems>
              {splits.map((split) => {
                const labelled = (key: string, amount: string) =>
                  !isZeroMoney(amount) &&
                  `${t(`orders.payment.${key}`)}: ${formatMoney(amount, split.currency, locale)}`

                return (
                  <RecordItem
                    key={split.id}
                    title={t('orders.payment.share')}
                    details={[
                      labelled('captured', split.captured_amount),
                      labelled('refunded', split.refunded_amount),
                      labelled('refundable', split.refundable_amount),
                    ]}
                    amount={formatMoney(split.authorized_amount, split.currency, locale)}
                  />
                )
              })}
            </RecordItems>
          </div>
        )}
        {/* Every order here is a seller's, so a placed one always says its fee. */}
        <OrderTotalsRows order={order} showCommission={!!order.completed_at} />
      </Card>
    </Section>
  )
}
