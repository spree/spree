// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

import type { CountryCode } from '../generated'
import type { CurrencyCode } from '../generated'
import type { LocaleCode } from '../generated'

export type MarketUpdateParams = {
  /** Display name, unique within the store. */
  name?: string
  /** ISO 4217 currency code. */
  currency?: CurrencyCode
  /** Locale used as the market default. Always part of `supported_locales`. */
  default_locale?: LocaleCode
  /**
   * Whether the prices entered for this market include tax. True charges every customer the price
   * as entered, with their tax inside it; false adds tax at checkout.
   */
  tax_inclusive?: boolean
  /**
   * Shorthand of the tax engine that prices this market, from the tax providers endpoint. Null uses
   * the installation default.
   */
  tax_provider?: string | null
  /**
   * The company that sells in this market, printed on its invoices. Null uses the store's default
   * business entity.
   */
  business_entity_id?: string | null
  /**
   * How many days after ordering a customer can open a return or an exchange, 30 unless set. Null
   * means no limit. Staff can open one at any time.
   */
  return_window_days?: number | null
  /**
   * How many days after delivery a customer can withdraw from the purchase, 14 unless set, the
   * minimum in the EU. Null means the market grants no such right.
   */
  withdrawal_period_days?: number | null
  /** Setting true demotes the previous default market of the store. */
  default?: boolean
  /** Sort order within the store; lower comes first. */
  position?: number
  /** Locales available in this market. The default locale is always included. */
  supported_locales?: LocaleCode[]
  /** ISO 3166-1 alpha-2 codes of the countries in this market. At least one is required. */
  country_codes?: CountryCode[]
}
