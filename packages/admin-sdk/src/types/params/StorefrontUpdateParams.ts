// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type StorefrontUpdateParams = {
  /**
   * The address customers shop at. Only its scheme, host and port are kept; `https` is assumed
   * without a scheme.
   */
  storefront_url?: string
  /**
   * The store-wide default for what visitors can see. Under company_required, signed-in buyers
   * without an active company also get no prices or checkout. Channels fall back to it when they
   * don't set their own.
   */
  storefront_access?: 'public' | 'prices_hidden' | 'login_required' | 'company_required'
  /** The store-wide default for guest checkout. Channels fall back to it. */
  guest_checkout?: boolean
  /**
   * Whether customers can register a company on the storefront. Off by default. Companies staff
   * create and company invitations work either way.
   */
  company_registration?: boolean
  /**
   * Whether a company a customer registers is active right away. When false, the default, it stays
   * `pending`, with no prices or orders of its own, until staff approve it.
   */
  auto_approve_companies?: boolean
  /**
   * Whether customers have to confirm their email address before they can sign in with a password.
   * Off by default. Accounts created before it was turned on are not asked. A company a customer
   * registers has no prices or orders until they confirm their address, whatever this says.
   */
  require_customer_email_confirmation?: boolean
  /**
   * Whether the storefront shows sellers: a directory, seller profiles and "Sold by" links. Off by
   * default. It only decides what the storefront displays: sellers, their orders and payouts, and
   * the Store API seller endpoints work either way.
   */
  seller_pages?: boolean
  /** Always show a confirmation step in checkout, even when no payment method requires one. */
  always_include_confirm_step?: boolean
  /** Shows a company field on address forms. */
  company_field_enabled?: boolean
  /** Makes a phone number mandatory on customer addresses. */
  address_requires_phone?: boolean
}
