// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type ReturnRefundParams = {
  /** Defaults to the value of what was actually received, plus `delivery_amount`. */
  amount?: string
  /**
   * What to give back for delivery, tax included, up to `delivery_refundable_total`.
   * `suggested_delivery_refund` is the cheapest standard delivery once the whole order has come
   * back. Replaces what the return gave back for delivery before; omit to keep it.
   */
  delivery_amount?: string
  /**
   * `store_credit` issues credit immediately; `original_payment` (the default) refunds through the
   * gateway that took the money.
   */
  refund_method?: 'original_payment' | 'store_credit'
}
