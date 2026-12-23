// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type StorefrontUpdateParams = {
  /**
   * The address customers shop at. Leave it out to keep the saved one and only turn sync on. Only
   * its scheme, host and port are kept; `https` is assumed without a scheme.
   */
  storefront_url?: string
}
