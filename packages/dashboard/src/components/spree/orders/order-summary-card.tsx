import type { Order } from '@spree/admin-sdk'
import type { CurrencyCode, LocaleCode } from '@spree/core'
import {
  ActorLabel,
  LocaleLabel,
  OrderTotalsRows,
  SummaryRow,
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
  Separator,
} from '@spree/dashboard-ui'
import { ReceiptTextIcon } from '@spree/dashboard-ui/icons'
import { Link } from '@tanstack/react-router'
import i18n from 'i18next'
import { useTranslation } from 'react-i18next'
import { useSeller } from '../../../hooks/use-sellers'
import { orderGroupSearch } from '../../../lib/order-group-search'
import { OrderTaxNote } from './order-adjustments-cards'

export function formatDate(iso: string | null) {
  if (!iso) return '—'
  return new Date(iso).toLocaleDateString(i18n.language, {
    month: 'short',
    day: 'numeric',
    year: 'numeric',
    hour: 'numeric',
    minute: '2-digit',
  })
}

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

  return (
    <>
      {/* Keyed on the status rather than the timestamp: resuming an order
            puts it back to placed but leaves the cancellation stamps as
            history, and that history should stop being reported as the order's
            current state. */}
      {order.status === 'canceled' && order.canceled_at && (
        <>
          <SummaryRow
            label={t('admin.orders.detail.summary.canceled_at')}
            value={formatDate(order.canceled_at)}
          />
          {order.canceler && (
            <SummaryRow
              label={t('admin.orders.detail.summary.canceler')}
              value={<ActorLabel actor={order.canceler} />}
            />
          )}
          {order.cancel_reason_name && (
            <SummaryRow
              label={t('admin.orders.detail.summary.cancel_reason')}
              value={order.cancel_reason_name}
            />
          )}
          {order.cancel_note && (
            <SummaryRow
              label={t('admin.orders.detail.summary.cancel_note')}
              value={order.cancel_note}
            />
          )}
          <Separator />
        </>
      )}

      {order.created_by && (
        <SummaryRow
          label={t('admin.pages.orders.detail.summary.created_by')}
          value={<ActorLabel actor={order.created_by} />}
        />
      )}
      <SummaryRow label={t('admin.fields.created_at.label')} value={formatDate(order.created_at)} />
      {order.completed_at && (
        <SummaryRow
          label={t('admin.fields.completed_at.label')}
          value={formatDate(order.completed_at)}
        />
      )}
      {order.approved_at && order.approver && (
        <SummaryRow
          label={t('admin.orders.detail.summary.approved_by')}
          value={<ActorLabel actor={order.approver} />}
        />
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
      <SummaryRow
        label={t('admin.fields.order.seller.label')}
        value={
          order.seller_id ? (
            <Link
              to="/$storeId/sellers/$sellerId"
              params={{ storeId, sellerId: order.seller_id }}
              className="link"
            >
              {seller?.name ?? (isLoading ? '—' : order.seller_id)}
            </Link>
          ) : (
            t('admin.fields.order.seller.first_party')
          )
        }
      />
      {order.order_group_id && (
        <SummaryRow
          label={t('admin.orders.detail.order_group_part_of')}
          value={
            <Link
              to="/$storeId/orders"
              params={{ storeId }}
              search={orderGroupSearch(order.order_group_id)}
              className="link"
            >
              {t('admin.orders.detail.order_group_view_all')}
            </Link>
          }
        />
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
      <CardContent className="flex flex-col">
        <OrderHistoryRows order={order} />
        <OrderSellerRows order={order} />
        <PurchaseContextRows
          channel={order.channel}
          market={order.market}
          locale={order.locale}
          currency={order.currency}
        />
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
        <SectionTitle>
          <ReceiptTextIcon className="size-4" />
          {t('admin.pages.orders.detail.section_summary')}
        </SectionTitle>
      </SectionHeader>
      <Card>
        <OrderTotals order={order} />
        <CardContent className="flex flex-col border-t border-border-subtle">
          <OrderHistoryRows order={order} />
          <PurchaseContextRows
            channel={order.channel}
            market={order.market}
            locale={order.locale}
            currency={order.currency}
          />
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
        <SummaryRow
          label={t('admin.pages.orders.detail.summary.channel')}
          value={
            <Link
              to="/$storeId/settings/channels"
              params={{ storeId }}
              search={{ edit: channel.id }}
              className="link"
            >
              {channel.name}
            </Link>
          }
        />
      )}

      {market && (
        <SummaryRow
          label={t('admin.pages.orders.detail.summary.market')}
          value={
            <Link
              to="/$storeId/settings/markets"
              params={{ storeId }}
              search={{ edit: market.id }}
              className="link"
            >
              {market.name}
            </Link>
          }
        />
      )}
      <SummaryRow
        label={t('admin.pages.orders.detail.summary.locale')}
        value={locale ? <LocaleLabel code={locale} /> : '—'}
      />
      <SummaryRow
        label={t('admin.fields.currency.label')}
        value={<CurrencyLabel code={currency} />}
      />
    </>
  )
}
