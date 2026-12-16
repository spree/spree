// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type RefundCreateParams = {
  payment_id: string
  amount: string
  /**
   * Defaults to the store's first refund reason, or to return processing for a refund naming a
   * return.
   */
  refund_reason_id?: string
  /**
   * The return on this order (`ret_…`) the refund pays for. The refund is linked to it, cannot
   * exceed what the return is still owed, and marks the return refunded. A return paid by several
   * payments is refunded through its own refund action instead.
   */
  originator_id?: string
}
