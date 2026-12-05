import type { CreditCard, Payment, PaymentSource } from '@spree/admin-sdk'
import { cardBrandLabel, PaymentIcon } from '@spree/dashboard-ui'
import { BanknoteIcon, CreditCardIcon, WalletIcon } from '@spree/dashboard-ui/icons'

type PaidWith = Pick<Payment, 'source' | 'source_type' | 'payment_method'>

/** The card a payment was made with, when it was made with one. */
export function paymentCard(payment: PaidWith): CreditCard | null {
  return payment.source_type === 'credit_card' && payment.source
    ? (payment.source as CreditCard)
    : null
}

/**
 * Another way to pay that names itself: Klarna, PayPal, iDEAL. A plain source
 * says nothing more than its payment method does.
 */
function namedSource(payment: PaidWith): PaymentSource | null {
  if (payment.source_type !== 'payment_source' || !payment.source) return null

  const source = payment.source as PaymentSource
  return source.type === 'payment_source' ? null : source
}

/**
 * What the customer paid with, in a few words: the card's brand and last
 * digits, the source's own name, store credit, or the payment method's name.
 */
export function paymentSourceLabel(payment: PaidWith, t: (key: string) => string): string {
  const card = paymentCard(payment)
  if (card) {
    const brand = cardBrandLabel(card.brand) ?? t('admin.orders.detail.payments_table.card')
    return card.last4 ? `${brand} •••• ${card.last4}` : brand
  }
  if (payment.source_type === 'store_credit') {
    return t('admin.orders.detail.payments_table.store_credit')
  }
  return namedSource(payment)?.display_name ?? payment.payment_method?.name ?? '—'
}

/**
 * The mark of what the customer paid with. Store credit, offline methods and
 * anything without a mark of its own get a plain tile of the same size.
 */
export function PaymentSourceIcon({
  payment,
  className,
}: {
  payment: PaidWith
  className?: string
}) {
  const card = paymentCard(payment)
  if (card) {
    return <PaymentIcon name={card.brand} fallback={<CreditCardIcon />} className={className} />
  }
  if (payment.source_type === 'store_credit') {
    return <PaymentIcon name={null} fallback={<WalletIcon />} className={className} />
  }

  return (
    <PaymentIcon
      name={namedSource(payment)?.type}
      // No source at all is an offline method: a check, cash, a bank transfer.
      fallback={payment.source_type ? <CreditCardIcon /> : <BanknoteIcon />}
      className={className}
    />
  )
}
