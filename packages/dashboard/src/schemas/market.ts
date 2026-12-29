import type { MarketCreateParams, MarketUpdateParams } from '@spree/admin-sdk'
import type { LocaleCode } from '@spree/core'
import {
  countryCodeSchema,
  currencyCodeSchema,
  i18n,
  storedLocaleCodeSchema,
} from '@spree/dashboard-core'
import { requiredMessage } from '@spree/dashboard-ui'
import type { DefaultValues } from 'react-hook-form'
import { z } from 'zod/v4'

// Emptied, the input sends null: no return limit, or no right to withdraw.
const nullableDays = (field: 'return_window_days' | 'withdrawal_period_days') => {
  const error = () =>
    i18n.t('admin.validation.positive_number', {
      field: i18n.t(`admin.fields.market.${field}.label`),
    })
  return z.union([z.null(), z.coerce.number({ error }).int({ error }).min(1, { error })])
}

export const marketFormSchema = z.object({
  name: z.string().min(1, { error: requiredMessage('name') }),
  currency: currencyCodeSchema,
  // Only required here, not checked against the locale list: a market saved
  // before the list was enforced keeps its locale until someone changes it,
  // and the server names any changed code it does not list.
  default_locale: z.custom<LocaleCode>((value) => typeof value === 'string' && value.length > 0, {
    error: requiredMessage('market.default_locale'),
  }),
  supported_locales: z.array(storedLocaleCodeSchema),
  tax_inclusive: z.boolean(),
  default: z.boolean(),
  country_codes: z
    .array(countryCodeSchema)
    .min(1, { error: requiredMessage('market.country_codes') }),
  // Empty means the installation default rather than "no tax".
  tax_provider: z.string().optional(),
  // Empty means the store's default business entity.
  business_entity_id: z.string().optional(),
  return_window_days: nullableDays('return_window_days'),
  withdrawal_period_days: nullableDays('withdrawal_period_days'),
})

export type MarketFormValues = z.infer<typeof marketFormSchema>

// No currency: a new market takes the store's, and an edited one its own.
export const MARKET_DEFAULTS: DefaultValues<MarketFormValues> = {
  name: '',
  supported_locales: [],
  tax_inclusive: false,
  default: false,
  country_codes: [],
  tax_provider: '',
  business_entity_id: '',
  // What a market the API creates without them gets.
  return_window_days: 30,
  withdrawal_period_days: 14,
}

export function marketValuesToParams(v: MarketFormValues): MarketCreateParams & MarketUpdateParams {
  return {
    name: v.name,
    currency: v.currency,
    default_locale: v.default_locale as LocaleCode,
    // The default locale is always implicitly included server-side; strip
    // duplicates here so the request stays compact.
    supported_locales: v.supported_locales.filter((l) => l !== v.default_locale) as LocaleCode[],
    tax_inclusive: v.tax_inclusive,
    default: v.default,
    country_codes: v.country_codes,
    tax_provider: v.tax_provider || null,
    business_entity_id: v.business_entity_id || null,
    return_window_days: v.return_window_days,
    withdrawal_period_days: v.withdrawal_period_days,
  }
}
