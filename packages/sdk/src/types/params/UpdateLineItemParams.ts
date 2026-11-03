// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

import type { CustomFieldEntryParams } from './CustomFieldEntryParams'
import type { GiftCardRecipientParams } from './GiftCardRecipientParams'

export type UpdateLineItemParams = {
  /** At least 1. Remove an item with DELETE. */
  quantity?: number
  /** Write-only key-value metadata, merged with what the line item has. */
  metadata?: Record<string, unknown>
  /**
   * Values for the fields customers fill in when buying this product, changed on this line. Blank
   * removes a value; fields not named keep theirs. A key the product does not take is refused.
   */
  custom_fields?: CustomFieldEntryParams[]
  /** Replaces who a gift card line is for. Only accepted on a gift card line. */
  recipient?: GiftCardRecipientParams
}
