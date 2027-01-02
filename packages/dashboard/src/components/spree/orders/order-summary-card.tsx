import type { Order } from '@spree/admin-sdk'
import type { CurrencyCode, LocaleCode } from '@spree/core'
import {
  ActorLabel,
  DetailList,
  formatStoreDateTime,
  LocaleLabel,
  OrderTotalsRows,
  ReadRow,
  useStore,
} from '@spree/dashboard-core'
import {
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  CurrencyLabel,
  Section,
  SectionHeader,
  SectionTitle,
} from '@spree/dashboard-ui'
import { ReceiptTextIcon } from '@spree/dashboard-ui/icons'
import { Link } from '@tanstack/react-router'
import { useTranslation } from 'react-i18next'
import { useSeller } from '../../../hooks/use-sellers'
import { orderGroupSearch } from '../../../lib/order-group-search'
import { OrderTaxNote } from './order-adjustments-cards'

/** The order's totals, as the payments card and `OrderSummaryCard` show them. */
export function OrderTotals({ order }: { order: Order }) {
  return (
    <OrderTotalsRows
      order={order}
      showCommission={!!order.completed_at && !!order.seller_id}
      taxNote={<OrderTaxNote order={order} />}
    />
  )
}

/** Who created, approved or canceled the order and when. */
function OrderHistoryRows({ order }: { order: Order }) {
  const { t } = useTranslation()
  const { timezone } = useStore()

  return (
    <>
      {/* Keyed on the status rather than the timestamp: resuming an order
            puts it back to placed but leaves the cancellation stamps as
            history, and that history should stop being reported as the order's
            current state. */}
      {order.status === 'canceled' && order.canceled_at && (
        <>
          <ReadRow label={t('admin.orders.detail.summary.canceled_at')}>
            {formatStoreDateTime(order.canceled_at, timezone)}
          </ReadRow>
          {order.canceler && (
            <ReadRow label={t('admin.orders.detail.summary.canceler')}>
              <ActorLabel actor={order.canceler} />
            </ReadRow>
          )}
          {order.cancel_reason_name && (
            <ReadRow label={t('admin.orders.detail.summary.cancel_reason')}>
              {order.cancel_reason_name}
            </ReadRow>
          )}
          {order.cancel_note && (
            <ReadRow label={t('admin.orders.detail.summary.cancel_note')}>
              {order.cancel_note}
            </ReadRow>
          )}
        </>
      )}

      {order.created_by && (
        <ReadRow label={t('admin.pages.orders.detail.summary.created_by')}>
          <ActorLabel actor={order.created_by} />
        </ReadRow>
      )}
      <ReadRow label={t('admin.fields.created_at.label')}>
        {formatStoreDateTime(order.created_at, timezone)}
      </ReadRow>
      {order.completed_at && (
        <ReadRow label={t('admin.fields.completed_at.label')}>
          {formatStoreDateTime(order.completed_at, timezone)}
        </ReadRow>
      )}
      {order.approved_at && order.approver && (
        <ReadRow label={t('admin.orders.detail.summary.approved_by')}>
          <ActorLabel actor={order.approver} />
        </ReadRow>
      )}
    </>
  )
}

/**
 * Who sold the order, and the rest of the purchase when one checkout was split
 * between sellers. Nothing for an ordinary order, so a store that sells only
 * its own goods never sees it.
 */
function OrderSellerRows({ order }: { order: Order }) {
  const { t } = useTranslation()
  const { storeId } = useStore()
  const { data: seller, isLoading } = useSeller(order.seller_id ?? undefined)

  if (!order.seller_id && !order.order_group_id) return null

  return (
    <>
      <ReadRow label={t('admin.fields.order.seller.label')}>
        {order.seller_id ? (
          <Link
            to="/$storeId/sellers/$sellerId"
            params={{ storeId, sellerId: order.seller_id }}
            className="link"
          >
            {seller?.name ?? (isLoading ? '—' : order.seller_id)}
          </Link>
        ) : (
          t('admin.fields.order.seller.first_party')
        )}
      </ReadRow>
      {order.order_group_id && (
        <ReadRow label={t('admin.orders.detail.order_group_part_of')}>
          <Link
            to="/$storeId/orders"
            params={{ storeId }}
            search={orderGroupSearch(order.order_group_id)}
            className="link"
          >
            {t('admin.orders.detail.order_group_view_all')}
          </Link>
        </ReadRow>
      )}
    </>
  )
}

/** Who placed, approved or canceled the order and when, who sold it and where. */
export function OrderDetailsCard({ order }: { order: Order }) {
  const { t } = useTranslation()

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.orders.detail.details.title')}</CardTitle>
      </CardHeader>
      <CardContent>
        <DetailList>
          <OrderHistoryRows order={order} />
          <OrderSellerRows order={order} />
          <PurchaseContextRows
            channel={order.channel}
            market={order.market}
            locale={order.locale}
            currency={order.currency}
          />
        </DetailList>
      </CardContent>
    </Card>
  )
}

/**
 * The order's totals and details in one section, for a plugin page that works
 * on an order in its own layout. The order page shows them separately.
 */
export function OrderSummaryCard({ order }: { order: Order }) {
  const { t } = useTranslation()

  return (
    <Section>
      <SectionHeader>
        <SectionTitle tint="green">
          <ReceiptTextIcon className="size-4" />
          {t('admin.pages.orders.detail.section_summary')}
        </SectionTitle>
      </SectionHeader>
      <Card>
        <OrderTotals order={order} />
        <CardContent className="mx-5 border-t border-border-subtle px-0">
          <DetailList>
            <OrderHistoryRows order={order} />
            <PurchaseContextRows
              channel={order.channel}
              market={order.market}
              locale={order.locale}
              currency={order.currency}
            />
          </DetailList>
        </CardContent>
      </Card>
    </Section>
  )
}

/** Where a purchase was made: its sales channel, market, language and currency. */
export function PurchaseContextRows({
  channel,
  market,
  locale,
  currency,
}: {
  channel?: { id: string; name: string } | null
  market?: { id: string; name: string } | null
  locale: LocaleCode | null
  currency: CurrencyCode
}) {
  const { t } = useTranslation()
  const { storeId } = useStore()

  return (
    <>
      {channel && (
        <ReadRow label={t('admin.pages.orders.detail.summary.channel')}>
          <Link
            to="/$storeId/settings/channels"
            params={{ storeId }}
            search={{ edit: channel.id }}
            className="link"
          >
            {channel.name}
          </Link>
        </ReadRow>
      )}

      {market && (
        <ReadRow label={t('admin.pages.orders.detail.summary.market')}>
          <Link
            to="/$storeId/settings/markets"
            params={{ storeId }}
            search={{ edit: market.id }}
            className="link"
          >
            {market.name}
          </Link>
        </ReadRow>
      )}
      <ReadRow label={t('admin.pages.orders.detail.summary.locale')}>
        {locale ? <LocaleLabel code={locale} /> : '—'}
      </ReadRow>
      <ReadRow label={t('admin.fields.currency.label')}>
        <CurrencyLabel code={currency} />
      </ReadRow>
    </>
  )
}
