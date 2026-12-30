// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

import type { CustomFieldValueParams } from './CustomFieldValueParams'
import type { PriceParams } from './PriceParams'
import type { ProductDigitalAssetParams } from './ProductDigitalAssetParams'
import type { ProductMediaParams } from './ProductMediaParams'
import type { ProductPublicationParams } from './ProductPublicationParams'
import type { ProductVariantParams } from './ProductVariantParams'
import type { PublicationParams } from './PublicationParams'

export type ProductUpdateParams = {
  /**
   * Identities the record has in external systems, keyed by system: the same
   * `{ system: external_id }` map the Admin API renders, so what you read can be sent straight
   * back. Systems you do not name keep the reference they have. A list of `{ system, external_id }`
   * entries is accepted too.
   */
  external_references?: Record<string, unknown>
  name?: string
  /** Rich text HTML. Reads come back as this (plain text) plus `description_html`. */
  description?: string
  slug?: string
  /** The values listed are the built-in ones; extensions may add more. */
  status?: 'draft' | 'active' | 'archived' | (string & {})
  meta_title?: string
  meta_description?: string
  meta_keywords?: string
  tax_category_id?: string
  /**
   * The product type this product is created from (`pt_...`). Its option types and categories seed
   * onto the product and its custom field definitions drive the product form. Editing the type
   * later never rewrites existing products.
   */
  product_type_id?: string | null
  /**
   * The delivery profile deciding how this product ships (`fp_...`); null falls back to the store
   * default.
   */
  delivery_profile_id?: string | null
  /**
   * @deprecated Add a product or category rule whose `match_policy` is `none` to every promotion
   * that should skip the product. Removed in 6.6.
   */
  promotionable?: boolean
  /**
   * Sell this product as a gift card. Each variant is a denomination priced at its face value; a
   * paid order issues one card per unit and emails it to the recipient. Turning it on stops
   * inventory tracking, tax and promotions and moves the product to digital delivery. Not available
   * to sellers.
   */
  gift_card?: boolean
  /**
   * Whether customers may send this product back through self-service returns. False for final
   * sale, or goods exempt from the EU right of withdrawal. Variants may override it.
   */
  returnable?: boolean
  tags?: string[]
  category_ids?: string[]
  /**
   * Collections this product is hand-picked into. Memberships created by collection rules are kept.
   */
  collection_ids?: string[]
  metadata?: Record<string, unknown>
  /**
   * Shorthand for a simple (no-options) product: per-currency prices that forward to the product's
   * sole variant. For products with options, set prices per variant under `variants` instead. Don't
   * pass both.
   */
  prices?: PriceParams[]
  /** Custom field values, each validated against its definition. */
  custom_fields?: CustomFieldValueParams[]
  /**
   * Media written with the product. Entries with `id` update an existing asset; entries with
   * `signed_id` attach a fresh upload; an external video needs only its URL.
   */
  media?: ProductMediaParams[]
  /**
   * Downloadable files written with the product. Each entry carries a `signed_id` (an upload to
   * private storage) or a `provider_type` (a provider-backed asset), and attaches to the default
   * variant unless `variant_id` is given. An `id` updates that asset in place, so replaying the
   * list does not duplicate it; removal uses the nested digital assets endpoint.
   */
  digital_assets?: ProductDigitalAssetParams[]
  /**
   * Which markets may see and buy the product: `all` (the default), `all_except` the markets in
   * `market_ids`, or `only` those markets. A product a market excludes is hidden there everywhere,
   * including its own URL.
   */
  market_availability?: 'all' | 'all_except' | 'only'
  /** The markets `market_availability` names (`mkt_...`). Required unless the mode is `all`. */
  market_ids?: string[]
  /**
   * The complete set of channels the product is published on, saved with it. Channels left out are
   * unpublished. Omit to leave publishing as it is.
   */
  publications?: PublicationParams[]
  /** @deprecated Use `publications`. Removed in 6.6. */
  product_publications?: ProductPublicationParams[]
  /**
   * Every purchasable attribute (sku, prices, stock, weight, dimensions) lives on variants. An
   * entry without `options` upserts onto the default variant of a simple product; pass `id` to
   * update an existing variant.
   */
  variants?: ProductVariantParams[]
}
