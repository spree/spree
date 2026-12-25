// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type StorefrontUpdateParams = {
  /**
   * The address customers shop at. Only its scheme, host and port are kept; `https` is assumed
   * without a scheme.
   */
  storefront_url?: string
  /**
   * The store-wide default for what anonymous visitors can see. Channels fall back to it when they
   * don't set their own.
   */
  storefront_access?: 'public' | 'prices_hidden' | 'login_required'
  /** The store-wide default for guest checkout. Channels fall back to it. */
  guest_checkout?: boolean
  /** Always show a confirmation step in checkout, even when no payment method requires one. */
  always_include_confirm_step?: boolean
  /** Shows a company field on address forms. */
  company_field_enabled?: boolean
  /** Makes a phone number mandatory on customer addresses. */
  address_requires_phone?: boolean
}
