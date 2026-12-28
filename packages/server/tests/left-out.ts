const COUNTER = 'counter cache kept by Ruby callbacks; count the rows instead'
const NO_PUBLIC_ID = 'Rails gives the record no prefixed id'
const CREDENTIAL = 'credential'
const SIGN_IN = 'sign-in state'
const PARTIAL_TOTAL = 'step of the tax calculation, not an amount to show'
const LOCK = 'optimistic lock of the Ruby model'
const LEGACY_GEO = 'replaced by the ISO code'
const PAPERCLIP = 'unused since files moved to Active Storage'
const CHAINED = 'reached through another association; read it through the one in between'

interface LeftOut {
  columns?: Record<string, string>
  associations?: Record<string, string>
}

/**
 * What the models leave out of the tables they cover, and why. The schema check
 * fails for a column or an association that is neither in a model nor here.
 */
export const leftOut: Record<string, LeftOut> = {
  spree_addresses: {
    columns: { country_id: LEGACY_GEO, state_id: LEGACY_GEO },
  },
  spree_carts: {
    columns: {
      token: CREDENTIAL,
      lock_version: LOCK,
      completing_at: 'lock held while the cart becomes an order',
      last_ip_address: 'personal data the API does not return',
      taxable_adjustment_total: PARTIAL_TOTAL,
      non_taxable_adjustment_total: PARTIAL_TOTAL,
    },
    associations: { variants: CHAINED, products: CHAINED },
  },
  spree_customers: {
    columns: {
      password_digest: CREDENTIAL,
      failed_attempts: SIGN_IN,
      locked_at: SIGN_IN,
      password_changed_at: SIGN_IN,
    },
    associations: { completed_order_line_items: CHAINED },
  },
  spree_line_items: {
    columns: {
      taxable_adjustment_total: PARTIAL_TOTAL,
      non_taxable_adjustment_total: PARTIAL_TOTAL,
    },
    associations: { product: CHAINED },
  },
  spree_media: {
    columns: {
      type: 'subclasses were removed; media_type says what the file is',
      session_id: 'groups the uploads of an unsaved form',
      attachment_content_type: PAPERCLIP,
      attachment_file_name: PAPERCLIP,
      attachment_file_size: PAPERCLIP,
      attachment_height: PAPERCLIP,
      attachment_updated_at: PAPERCLIP,
      attachment_width: PAPERCLIP,
    },
  },
  spree_orders: {
    columns: {
      token: CREDENTIAL,
      lock_version: LOCK,
      channel: 'replaced by channel_id',
      last_ip_address: 'personal data the API does not return',
      signup_for_an_account: 'checkout form state',
      taxable_adjustment_total: PARTIAL_TOTAL,
      non_taxable_adjustment_total: PARTIAL_TOTAL,
    },
    associations: { variants: CHAINED, products: CHAINED },
  },
  spree_product_translations: {
    columns: { id: NO_PUBLIC_ID },
  },
  spree_products: {
    columns: {
      variant_count: COUNTER,
      categories_count: COUNTER,
      collections_count: COUNTER,
      media_count: COUNTER,
      units_sold_count: 'best-seller ranking, refreshed by a job; use the reports',
      revenue: 'best-seller ranking, refreshed by a job; use the reports',
      promotionable: 'deprecated, removed in Spree 6.6',
    },
    associations: {
      line_items: CHAINED,
      orders: CHAINED,
      completed_orders: CHAINED,
      variant_images: CHAINED,
    },
  },
  spree_variant_media: {
    columns: { id: NO_PUBLIC_ID },
  },
  spree_variants: {
    columns: {
      media_count: COUNTER,
      is_master: 'every variant is an ordinary one since Spree 6',
    },
    associations: { orders: CHAINED },
  },
}

/** Rails associations whose name only makes sense in Ruby. */
export const renamedAssociations: Record<string, string> = {
  'spree_product_translations.translated_model': 'product',
  'spree_variant_media.asset': 'media',
}
