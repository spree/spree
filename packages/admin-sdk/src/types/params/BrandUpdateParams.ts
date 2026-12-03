// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

import type { CustomFieldValueParams } from './CustomFieldValueParams'

export type BrandUpdateParams = {
  name?: string
  /**
   * Unique within the store. Generated from the name when left out; renaming the brand keeps it.
   */
  slug?: string
  metadata?: Record<string, unknown> | null
  /** Custom field values, each validated against its definition. */
  custom_fields?: CustomFieldValueParams[]
}
