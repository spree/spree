import type { Order } from '@spree/admin-sdk'
import {
  type CurrencyCode,
  isZeroMoney,
  type LocaleCode,
  subtractMoney,
  sumMoney,
} from '@spree/core'
import { ActorLabel, isPositiveMoney, LocaleLabel, Money, useStore } from '@spree/dashboard-core'
import {
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  CurrencyLabel,
  cn,
  Section,
  SectionHeader,
  SectionTitle,
  Separator,
} from '@spree/dashboard-ui'
import { ReceiptTextIcon } from '@spree/dashboard-ui/icons'
import { Link } from '@tanstack/react-router'
import i18n from 'i18next'
import type { ReactNode } from 'react'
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

export function SummaryRow({
  label,
  value,
  bold,
  danger,
}: {
  label: string
  value: ReactNode
  bold?: boolean
  danger?: boolean
}) {
  return (
    <div className="flex items-center justify-between gap-4 py-3 first:pt-0 last:pb-0">
      <span className="text-base">{label}</span>
      <span
        className={cn('text-end text-base', bold && 'font-semibold', danger && 'text-destructive')}
      >
        {value}
      </span>
    </div>
  )
}

/**
 * What the order comes to, what was paid and what is still owed. Shown under
 * the payments, in the same card, so the money is read in one place.
 */
export function OrderTotals({ order }: { order: Order }) {
  const { t } = useTranslation()
  const outstanding = isPositiveMoney(order.amount_due)
  // Read off the order rather than summed from its commission lines: the
  // figures are persisted columns, so the fee VAT the platform files and the
  // seller reclaims is the same number everywhere it is shown.
  const commissionTaxed = isPositiveMoney(order.commission_tax_total)
  // Keyed on the seller, not on the amount: a zero-rated or exempt rate still
  // writes commission lines, and the card below lists them, so hiding the
  // summary at zero would have the two panels disagree about the same order.
  // A first-party order has no seller and is never commissioned.
  const showCommission = !!order.completed_at && !!order.seller_id

  return (
    <CardContent data-testid="order-totals" className="flex flex-col">
      <PurchaseTotalsRows purchase={order} taxNote={<OrderTaxNote order={order} />} />

      <Separator />

      <SummaryRow
        label={t('admin.orders.detail.summary.payment_total')}
        value={<Money amount={order.payment_total} currency={order.currency} />}
      />
      <SummaryRow
        label={t('admin.orders.detail.summary.outstanding_balance')}
        value={<Money amount={order.amount_due} currency={order.currency} />}
        bold={outstanding}
        danger={outstanding}
      />

      {/* Labelled "marketplace fee" rather than a bare "fee": Spree::Fee is
        a buyer-facing charge (handling, gift wrap, COD) that rolls into
        the order total, while this is billed to the seller and does not.
        The two must never read alike in one summary. */}
      {showCommission && (
        <>
          <Separator />
          <SummaryRow
            label={t('admin.orders.detail.summary.commission_fee')}
            value={<Money amount={order.commission_amount_total} currency={order.currency} />}
          />
          {commissionTaxed && (
            <SummaryRow
              label={t('admin.orders.detail.summary.commission_tax')}
              value={<Money amount={order.commission_tax_total} currency={order.currency} />}
            />
          )}
          <SummaryRow
            label={t('admin.orders.detail.summary.commission_total')}
            value={<Money amount={order.commission_total} currency={order.currency} />}
            bold
          />
        </>
      )}
    </CardContent>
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

/** The money fields a purchase's totals read; an order and a cart both carry them. */
export interface PurchaseTotals {
  currency: CurrencyCode
  completed_at: string | null
  item_total: string | null
  delivery_total: string | null
  discount_total: string | null
  adjustment_total: string | null
  included_tax_total: string | null
  additional_tax_total: string | null
  total: string | null
}

/**
 * The adjustments the summary has no row of its own for: manual discounts and
 * fees. `adjustment_total` also holds the promotions and the added tax, which
 * have their own rows, so showing it whole counted them twice.
 */
export function otherAdjustments(
  purchase: Pick<PurchaseTotals, 'adjustment_total' | 'discount_total' | 'additional_tax_total'>,
): string {
  return subtractMoney(
    purchase.adjustment_total ?? '0',
    sumMoney([purchase.discount_total, purchase.additional_tax_total]),
  )
}

/**
 * What a purchase comes to, from subtotal to total: its rows add up to the
 * total, with included tax shown for information. Shared by the order and
 * cart pages.
 */
export function PurchaseTotalsRows({
  purchase,
  taxNote,
}: {
  purchase: PurchaseTotals
  /** Shown under the tax row. */
  taxNote?: ReactNode
}) {
  const { t } = useTranslation()
  const adjustments = otherAdjustments(purchase)

  return (
    <>
      <SummaryRow
        label={t('admin.fields.subtotal.label')}
        value={<Money amount={purchase.item_total} currency={purchase.currency} />}
      />

      {isPositiveMoney(purchase.delivery_total) && (
        <SummaryRow
          label={t('admin.fields.shipping.label')}
          value={<Money amount={purchase.delivery_total} currency={purchase.currency} />}
        />
      )}

      {!isZeroMoney(purchase.discount_total) && (
        <SummaryRow
          label={t('admin.orders.detail.summary.promotions')}
          value={<Money amount={purchase.discount_total} currency={purchase.currency} />}
        />
      )}

      {!isZeroMoney(adjustments) && (
        <SummaryRow
          label={t('admin.orders.detail.summary.adjustments')}
          value={<Money amount={adjustments} currency={purchase.currency} />}
        />
      )}

      {isPositiveMoney(purchase.included_tax_total) && (
        <SummaryRow
          label={t('admin.orders.detail.summary.tax_included')}
          value={<Money amount={purchase.included_tax_total} currency={purchase.currency} />}
        />
      )}

      {(isPositiveMoney(purchase.additional_tax_total) ||
        (Boolean(purchase.completed_at) && isZeroMoney(purchase.included_tax_total))) && (
        <SummaryRow
          label={t('admin.orders.detail.summary.tax_additional')}
          value={<Money amount={purchase.additional_tax_total} currency={purchase.currency} />}
        />
      )}
      {taxNote}

      <Separator />

      <SummaryRow
        label={t('admin.fields.total.label')}
        value={<Money amount={purchase.total} currency={purchase.currency} />}
        bold
      />
    </>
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
