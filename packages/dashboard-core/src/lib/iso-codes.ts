import {
  CountryCode,
  CurrencyCode,
  isCountryCode,
  isCurrencyCode,
  isLocaleCode,
  LocaleCode,
} from '@spree/core'
import i18n from 'i18next'
import { z } from 'zod/v4'

export { isCountryCode, isCurrencyCode, isLocaleCode }

/** Whether a value is one of a code list's values, the server's own list. */
function listedIn<Code extends string>(list: Record<string, Code>) {
  const codes = new Set<unknown>(Object.values(list))
  return (value: unknown): value is Code => codes.has(value)
}

/**
 * A required country field. A form that allows leaving it blank widens it
 * with `.or(z.literal(''))` and sends `value || null` (or `|| undefined`).
 */
export const countryCodeSchema = z.custom<CountryCode>(listedIn(CountryCode), {
  error: () => i18n.t('admin.validation.country_required'),
})

/** A required currency field. See `countryCodeSchema`. */
export const currencyCodeSchema = z.custom<CurrencyCode>(listedIn(CurrencyCode), {
  error: () => i18n.t('admin.validation.currency_required'),
})

/** A required locale field. See `countryCodeSchema`. */
export const localeCodeSchema = z.custom<LocaleCode>(listedIn(LocaleCode), {
  error: () => i18n.t('admin.validation.locale_required'),
})

/**
 * A required locale whose value may predate the server's list, such as a
 * retained `sr-Latn`: any code passes, so a record can be saved with its
 * locale unchanged, and the server names a changed code it does not list,
 * under the field, rather than the form refusing to submit at all.
 */
export const storedLocaleCodeSchema = z.custom<LocaleCode>(
  (value) => typeof value === 'string' && value.length > 0,
  { error: () => i18n.t('admin.validation.locale_required') },
)
