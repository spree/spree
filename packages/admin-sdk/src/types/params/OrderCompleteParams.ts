// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type OrderCompleteParams = {
  payment_pending?: boolean
  /** Send the order confirmation email after completion. */
  notify_customer?: boolean
  /**
   * Completes the order even when it has no items, email, shipping address or delivery method, for
   * a phone or B2B order whose details follow. Requires `write_order_overrides`.
   */
  skip_requirements?: boolean
}
