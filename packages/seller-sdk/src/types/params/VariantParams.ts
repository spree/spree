// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

import type { CountryCode } from '../generated'
import type { CurrencyCode } from '../generated'
import type { DimensionUnit } from '../generated'
import type { StockLevelParams } from './StockLevelParams'
import type { VariantOptionParams } from './VariantOptionParams'
import type { WeightUnit } from '../generated'

export type VariantParams = {
  sku?: string
  barcode?: string
  cost_price?: string | null
  cost_currency?: CurrencyCode
  weight?: number | null
  height?: number | null
  width?: number | null
  depth?: number | null
  /** Null falls back to the store's weight unit. */
  weight_unit?: WeightUnit | null
  /** Null falls back to the store's unit system. */
  dimensions_unit?: DimensionUnit | null
  hs_code?: string
  customs_description?: string
  country_of_origin?: CountryCode
  minimum_order_quantity?: number | null
  order_multiple?: number | null
  purchase_unit?: 'unit' | 'carton' | null
  /** How many units fill one carton. */
  units_per_carton?: number | null
  /**
   * The carton this variant is packed into: a package type of kind `carton`. Its dimensions are
   * shared by every product packed the same way, so a corrected carton size fixes all of them at
   * once.
   */
  carton_package_type_id?: string | null
  /** What one packed carton weighs, in the variant's weight unit. */
  carton_weight?: number | null
  /** How many cartons stack on one pallet. */
  cartons_per_pallet?: number | null
  track_inventory?: boolean
  /**
   * Sell this variant before it's in stock. Adds the pre-order label and ships-by promise; the cap
   * comes from `backorder_limit`, an incoming stock count, or backorder.
   */
  preorderable?: boolean
  /**
   * The "ships by" date shown to customers while the variant is a pre-order. Once it passes, the
   * variant is no longer a pre-order. Null clears it.
   */
  preorder_ships_at?: string | null
  /**
   * Maximum units sellable beyond available stock, capping backorders and pre-orders. Null is
   * unlimited.
   */
  backorder_limit?: number | null
  position?: number
  /**
   * One pair per option type the variant takes part in (size, color), naming an option type and
   * value the marketplace already defines (see `GET /option_types`). A seller cannot add to that
   * vocabulary, so an unknown name is refused with a 422.
   */
  options?: VariantOptionParams[]
  /**
   * Which of the marketplace's delivery profiles this offer ships under. Ignored on a variant of a
   * product the seller owns.
   */
  delivery_profile_id?: string | null
  /**
   * The base price in each currency. Replaces the whole set: a currency left out loses its price,
   * so resend every price to keep. Omit `prices` to leave them unchanged.
   */
  prices?: {
    /**
     * Omit to price in the request's currency: the `X-Spree-Currency` header or `currency`
     * parameter when the store supports it, otherwise the store's default currency.
     */
    currency?: CurrencyCode
    /**
     * A canonical decimal string (`"1234.56"`: period decimal, no grouping). The API does not parse
     * localized input.
     */
    amount: string
    compare_at_amount?: string | null
  }[]
  /**
   * Stock per location, at this seller's own locations only. A location that is not this seller's
   * is refused with a 404 and nothing is written.
   */
  stock_levels?: StockLevelParams[]
}
