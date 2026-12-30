// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

import type { CurrencyCode } from '../generated'
import type { ProductVariantParams } from './ProductVariantParams'
import type { SellerProductMediaParams } from './SellerProductMediaParams'

export type ProductUpdateParams = {
  name?: string
  description?: string
  slug?: string
  meta_title?: string
  meta_description?: string
  meta_keywords?: string
  metadata?: Record<string, unknown>
  /**
   * Whether customers may send this product back through self-service returns. False for final
   * sale, or goods exempt from the EU right of withdrawal. Variants may override it.
   */
  returnable?: boolean
  /**
   * The marketplace's product type this product is listed against, from the product types endpoint.
   * Null detaches it. Saving with a type seeds its option types onto the product.
   */
  product_type_id?: string | null
  /**
   * Which of the marketplace's delivery profiles the product ships under. A new product sent
   * without one lands on the profile marked default.
   */
  delivery_profile_id?: string
  /**
   * Which markets may see and buy the product: `all` (the default), `all_except` the markets in
   * `market_ids`, or `only` those markets. A product a market excludes is hidden there everywhere,
   * including its own URL.
   */
  market_availability?: 'all' | 'all_except' | 'only'
  /** The markets `market_availability` names (`mkt_...`). Required unless the mode is `all`. */
  market_ids?: string[]
  /**
   * Shorthand for a simple (no-options) product: per-currency prices that forward to the product's
   * sole variant.
   */
  prices?: {
    /** Omit to price in the store's currency. A seller has no currency of their own. */
    currency?: CurrencyCode
    /**
     * A canonical decimal string (`"1234.56"`: period decimal, no grouping). The API does not parse
     * localized input.
     */
    amount: string
    compare_at_amount?: string | null
  }[]
  /**
   * Files to add or update: `signed_id` attaches a fresh upload; `id` updates one already there. A
   * file left out stays; remove one with `DELETE /products/{product_id}/media/{id}`.
   */
  media?: SellerProductMediaParams[]
  /**
   * The variants, as a whole: one absent from the list is removed. Pass `id` to update an existing
   * variant.
   */
  variants?: ProductVariantParams[]
}
