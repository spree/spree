import { lazy, type ReactNode, Suspense } from 'react'
import { cn } from '../lib/utils'

const PaymentMark = lazy(() => import('./payment-marks'))

function paymentKey(name: string) {
  return name.toLowerCase().replace(/[^a-z0-9]/g, '')
}

/**
 * The mark of what a customer paid with: a card brand (`visa`), a wallet
 * (`apple_pay`), or another way to pay (`klarna`, `ideal`, `paypal`). Takes
 * the name as the Spree API sends it. A name without a mark, and no name at
 * all, draw `fallback` on a plain tile of the same size, so a list stays
 * aligned.
 *
 * Decorative: put the name beside it in text.
 *
 * @example
 *   <PaymentIcon name={card.brand} fallback={<CreditCardIcon />} />
 */
export function PaymentIcon({
  name,
  fallback,
  className,
}: {
  name: string | null | undefined
  /** An icon for a way to pay that has no mark of its own. */
  fallback?: ReactNode
  className?: string
}) {
  const plain = (
    <span className="flex size-full items-center justify-center bg-muted text-muted-foreground [&_svg]:size-[58%]">
      {fallback}
    </span>
  )

  return (
    <span
      aria-hidden
      data-slot="payment-icon"
      className={cn(
        // Every mark is drawn 5 by 3 on a ground of its own, the same in both themes.
        'inline-flex aspect-[5/3] h-6 shrink-0 overflow-hidden rounded-[4px] border border-border',
        className,
      )}
    >
      {name ? (
        <Suspense fallback={plain}>
          <PaymentMark name={paymentKey(name)} fallback={plain} />
        </Suspense>
      ) : (
        plain
      )}
    </span>
  )
}

const CARD_BRANDS: Record<string, string> = {
  visa: 'Visa',
  master: 'Mastercard',
  mastercard: 'Mastercard',
  americanexpress: 'American Express',
  amex: 'American Express',
  discover: 'Discover',
  dinersclub: 'Diners Club',
  diners: 'Diners Club',
  jcb: 'JCB',
  maestro: 'Maestro',
  unionpay: 'UnionPay',
}

/** A card brand's name as its owner writes it; an unknown brand reads as it was sent. */
export function cardBrandLabel(brand: string | null | undefined): string | null {
  if (!brand?.trim()) return null
  return CARD_BRANDS[paymentKey(brand)] ?? brand.trim()
}

const WALLETS: Record<string, string> = {
  applepay: 'Apple Pay',
  googlepay: 'Google Pay',
  samsungpay: 'Samsung Pay',
}

/** A wallet's name as its owner writes it; an unknown one reads as words. */
export function walletLabel(wallet: string): string {
  return WALLETS[paymentKey(wallet)] ?? wallet.replaceAll('_', ' ')
}
