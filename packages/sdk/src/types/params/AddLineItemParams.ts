// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

import type { CustomFieldEntryParams } from './CustomFieldEntryParams'
import type { GiftCardRecipientParams } from './GiftCardRecipientParams'

export type AddLineItemParams = {
  variant_id: string
  /** Defaults to 1. */
  quantity?: number
  /** Write-only key-value metadata. */
  metadata?: Record<string, unknown>
  /** Values for line item attributes an extension adds. */
  options?: Record<string, unknown>
  /**
   * Values for the fields customers fill in when buying this product, listed on the product with
   * `expand=line_item_fields`. An item joins a line of the same variant only when that line holds
   * the same values; otherwise it is a line of its own. A key the product does not take is refused.
   */
  custom_fields?: CustomFieldEntryParams[]
  /**
   * Who a gift card is for; only accepted when the variant is a gift card. Without it the card is
   * emailed to the order email. Adding the same denomination for a different recipient creates a
   * separate line.
   */
  recipient?: GiftCardRecipientParams
}
