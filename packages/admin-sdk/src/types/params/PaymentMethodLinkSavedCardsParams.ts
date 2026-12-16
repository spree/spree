// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type PaymentMethodLinkSavedCardsParams = {
  /**
   * Only provider customers created at or after this time. Omit to walk every customer; a full run
   * is safe to repeat, since cards already linked are skipped.
   */
  since?: string
}
