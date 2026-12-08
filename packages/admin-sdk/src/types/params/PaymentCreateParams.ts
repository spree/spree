// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type PaymentCreateParams = {
  payment_method_id: string
  /**
   * Defaults to what the order still owes after the payments already recorded on it (failed,
   * invalid and void payments are not counted).
   */
  amount?: string
  /**
   * A saved payment source of the order's customer (a credit card), charged with no buyer present.
   * Used only by payment methods that require a source, and refused for one that cannot charge it
   * unattended (`unattended_payments_supported` is false).
   */
  source_id?: string
}
