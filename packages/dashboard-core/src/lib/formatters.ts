import type { Price } from '@spree/admin-sdk'
import { type CurrencyCode, formatMoney } from '@spree/core'
import { activeDateLocale } from '@spree/dashboard-ui/lib/date-locale'
import { parseISO } from 'date-fns'
import { formatInTimeZone } from 'date-fns-tz'
import i18n from 'i18next'

export { formatMoney }

/**
 * A price's amount in its currency, in the admin's own number format. A unit
 * price keeps a fraction of a cent. `display_amount` is accepted and ignored
 * so callers built against the old shape keep compiling.
 */
export function formatPrice(
  price: (Pick<Price, 'amount' | 'currency'> & { display_amount?: string | null }) | null,
  locale: string = i18n.language || 'en',
) {
  if (!price?.amount || !price.currency) return '—'
  return formatMoney(price.amount, price.currency, locale, { unitPrice: true })
}

/**
 * Formats an API amount (a decimal string) in its currency, or answers
 * `fallback` when either is missing or `Intl` cannot format the pair.
 */
export function formatAmount(
  amount: string | null | undefined,
  currency: CurrencyCode | null | undefined,
  locale?: string,
  fallback = '—',
): string {
  if (!currency) return fallback
  return formatMoney(amount, currency, locale) || fallback
}

/** A date or time as the store keeps it, in the admin's language. */
export function formatStoreTime(iso: string, timezone: string, pattern: string) {
  return formatInTimeZone(parseISO(iso), timezone, pattern, { locale: activeDateLocale() })
}

export function formatStoreDateTime(iso: string, timezone: string) {
  return formatStoreTime(iso, timezone, 'PPP p')
}

export function formatStoreDate(iso: string, timezone: string) {
  return formatStoreTime(iso, timezone, 'PP')
}

const NAME_SUFFIXES = new Set(['jr', 'sr', 'ii', 'iii', 'iv', 'phd', 'md'])

const graphemes =
  typeof Intl.Segmenter === 'function'
    ? new Intl.Segmenter(undefined, { granularity: 'grapheme' })
    : null

// The first grapheme, not the first UTF-16 unit: `'🦊 Fox'.charAt(0)` is half
// a surrogate pair and renders as a broken glyph. Browsers without
// `Intl.Segmenter` (Firefox before 125) get the first code point.
function firstGrapheme(word: string): string {
  if (!graphemes) return Array.from(word)[0] ?? ''
  const [first] = graphemes.segment(word)
  return first?.segment ?? ''
}

/**
 * Up to two initials, from the first and last word, skipping suffixes such as
 * "III" after the second word (so a store called "Acme MD" keeps its "M").
 */
export function getInitials(fullName: string | null | undefined, fallback: string): string {
  const parts = (fullName ?? '')
    .trim()
    .split(/\s+/)
    .filter(
      (part, index) =>
        part && (index < 2 || !NAME_SUFFIXES.has(part.toLowerCase().replaceAll('.', ''))),
    )
  if (parts.length === 0) return firstGrapheme(fallback.trim()).toUpperCase()
  const first = firstGrapheme(parts[0])
  if (parts.length === 1) return first.toUpperCase()
  return (first + firstGrapheme(parts[parts.length - 1])).toUpperCase()
}
