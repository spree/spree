// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

import type { CustomFieldEntryParams } from './CustomFieldEntryParams'

export type LineItemInputParams = {
  variant_id: string
  /** Defaults to 1. */
  quantity?: number
  /** Key-value metadata, merged with what the line item has. */
  metadata?: Record<string, unknown>
  options?: Record<string, unknown>
  /**
   * Values for the fields customers fill in when buying this product, listed on the product with
   * `expand=line_item_fields`. The item sets the quantity of the variant's line holding the same
   * values, or adds a line of its own. A key the product does not take is refused.
   */
  custom_fields?: CustomFieldEntryParams[]
}
