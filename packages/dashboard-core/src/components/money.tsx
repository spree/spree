import type { CurrencyCode } from '@spree/core'
import { useMoneyLocale } from '../hooks/use-money-locale'
import { formatAmount } from '../lib/formatters'
import { useOptionalStore } from '../providers/store-provider'

/**
 * An API amount shown in the admin's own number format. Without a currency it
 * is shown in the store's default currency, for figures the API states in it
 * (a customer's total spent); the seller panel, which mounts no store, always
 * passes one.
 */
export function Money({
  amount,
  currency,
  fallback,
}: {
  amount: string | null | undefined
  currency?: CurrencyCode | null
  fallback?: string
}) {
  const locale = useMoneyLocale()
  const store = useOptionalStore()
  return <>{formatAmount(amount, currency ?? store?.defaultCurrency, locale, fallback)}</>
}
