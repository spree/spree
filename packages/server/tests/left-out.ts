const COUNTER = 'counter cache kept by Ruby callbacks; count the rows instead'
const NO_PUBLIC_ID = 'Rails gives the record no prefixed id'
const CREDENTIAL = 'credential'
const SIGN_IN = 'sign-in state'
const PARTIAL_TOTAL = 'step of the tax calculation, not an amount to show'
const LOCK = 'optimistic lock of the Ruby model'
const LEGACY_GEO = 'replaced by the ISO code'
const PAPERCLIP = 'unused since files moved to Active Storage'

/**
 * The columns the models leave out of the tables they cover, and why. The schema
 * check fails for a column that is neither in a model nor here.
 */
export const leftOut: Record<string, Record<string, string>> = {
  spree_addresses: {
    country_id: LEGACY_GEO,
    state_id: LEGACY_GEO,
  },
  spree_carts: {
    token: CREDENTIAL,
    lock_version: LOCK,
    completing_at: 'lock held while the cart becomes an order',
    last_ip_address: 'personal data the API does not return',
    taxable_adjustment_total: PARTIAL_TOTAL,
    non_taxable_adjustment_total: PARTIAL_TOTAL,
  },
  spree_custom_field_choice_translations: {
    id: NO_PUBLIC_ID,
  },
  spree_custom_field_definition_translations: {
    id: NO_PUBLIC_ID,
  },
  spree_custom_field_translations: {
    id: NO_PUBLIC_ID,
  },
  spree_customers: {
    password_digest: CREDENTIAL,
    failed_attempts: SIGN_IN,
    locked_at: SIGN_IN,
    password_changed_at: SIGN_IN,
  },
  spree_line_items: {
    taxable_adjustment_total: PARTIAL_TOTAL,
    non_taxable_adjustment_total: PARTIAL_TOTAL,
  },
  spree_media: {
    type: 'subclasses were removed; media_type says what the file is',
    session_id: 'groups the uploads of an unsaved form',
    attachment_content_type: PAPERCLIP,
    attachment_file_name: PAPERCLIP,
    attachment_file_size: PAPERCLIP,
    attachment_height: PAPERCLIP,
    attachment_updated_at: PAPERCLIP,
    attachment_width: PAPERCLIP,
  },
  spree_orders: {
    token: CREDENTIAL,
    lock_version: LOCK,
    channel: 'replaced by channel_id',
    last_ip_address: 'personal data the API does not return',
    signup_for_an_account: 'checkout form state',
    taxable_adjustment_total: PARTIAL_TOTAL,
    non_taxable_adjustment_total: PARTIAL_TOTAL,
  },
  spree_product_translations: {
    id: NO_PUBLIC_ID,
    meta_keywords: 'no longer translated; Rails reads the keywords from the product',
  },
  spree_products: {
    variant_count: COUNTER,
    categories_count: COUNTER,
    collections_count: COUNTER,
    media_count: COUNTER,
    units_sold_count: 'best-seller ranking, refreshed by a job; use the reports',
    revenue: 'best-seller ranking, refreshed by a job; use the reports',
    promotionable: 'deprecated, removed in Spree 6.6',
  },
  spree_variant_media: {
    id: NO_PUBLIC_ID,
  },
  spree_variants: {
    media_count: COUNTER,
    is_master: 'every variant is an ordinary one since Spree 6',
  },
}

const ONE_OF_MANY = 'can be any of many kinds of record; read it from the record'
const FILTERED_FIELDS = 'filter customFields on its definition'

/** The associations of covered tables that have no relation, and why. */
export const relationsLeftOut: Record<string, string> = {
  'spree_custom_fields.resource': ONE_OF_MANY,
  'spree_external_references.resource': ONE_OF_MANY,
  storefront_custom_fields: FILTERED_FIELDS,
  storefront_writable_custom_fields: FILTERED_FIELDS,
  translatable_custom_fields: FILTERED_FIELDS,
}
