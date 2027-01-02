import {
  type CurrencyCode,
  isPositiveMoney,
  isZeroMoney,
  subtractMoney,
  sumMoney,
} from '@spree/core'
import { CardContent, cn, Separator } from '@spree/dashboard-ui'
import type { ReactNode } from 'react'
import { useTranslation } from 'react-i18next'
import { Money } from './money'

/** A label and its value on one line of a summary. */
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
      <span className={cn('text-end text-base', bold && 'font-bold', danger && 'text-destructive')}>
        {value}
      </span>
    </div>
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
          label={t('admin.components.order_totals.promotions')}
          value={<Money amount={purchase.discount_total} currency={purchase.currency} />}
        />
      )}

      {!isZeroMoney(adjustments) && (
        <SummaryRow
          label={t('admin.components.order_totals.adjustments')}
          value={<Money amount={adjustments} currency={purchase.currency} />}
        />
      )}

      {isPositiveMoney(purchase.included_tax_total) && (
        <SummaryRow
          label={t('admin.components.order_totals.tax_included')}
          value={<Money amount={purchase.included_tax_total} currency={purchase.currency} />}
        />
      )}

      {(isPositiveMoney(purchase.additional_tax_total) ||
        (Boolean(purchase.completed_at) && isZeroMoney(purchase.included_tax_total))) && (
        <SummaryRow
          label={t('admin.components.order_totals.tax_additional')}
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

/** The figures an order's totals read; both the admin's and the seller's order carry them. */
export interface OrderTotalsValue extends PurchaseTotals {
  payment_total: string | null
  amount_due: string | null
  commission_amount_total: string | null
  commission_tax_total: string | null
  commission_total: string | null
}

/**
 * What an order comes to, what was paid and what is still owed, and what the
 * marketplace charged its seller. Shown under the payments, in the same card,
 * so the money is read in one place.
 */
export function OrderTotalsRows({
  order,
  showCommission,
  taxNote,
}: {
  order: OrderTotalsValue
  /**
   * Whether a seller sold this placed order. Decided by the seller and not by
   * the amount: a zero-rated fee is an answer too.
   */
  showCommission: boolean
  /** Shown under the tax row. */
  taxNote?: ReactNode
}) {
  const { t } = useTranslation()
  const outstanding = isPositiveMoney(order.amount_due)

  return (
    <CardContent data-testid="order-totals" className="flex flex-col">
      <PurchaseTotalsRows purchase={order} taxNote={taxNote} />

      <Separator />

      <SummaryRow
        label={t('admin.components.order_totals.payment_total')}
        value={<Money amount={order.payment_total} currency={order.currency} />}
      />
      <SummaryRow
        label={t('admin.components.order_totals.outstanding_balance')}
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
            label={t('admin.components.order_totals.commission_fee')}
            value={<Money amount={order.commission_amount_total} currency={order.currency} />}
          />
          {/* Its own row, since the seller reclaims it as input tax. */}
          {isPositiveMoney(order.commission_tax_total) && (
            <SummaryRow
              label={t('admin.components.order_totals.commission_tax')}
              value={<Money amount={order.commission_tax_total} currency={order.currency} />}
            />
          )}
          <SummaryRow
            label={t('admin.components.order_totals.commission_total')}
            value={<Money amount={order.commission_total} currency={order.currency} />}
            bold
          />
        </>
      )}
    </CardContent>
  )
}
