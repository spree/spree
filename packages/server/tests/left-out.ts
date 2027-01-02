const COUNTER = 'counter cache kept by Ruby callbacks; count the rows instead'
const NO_PUBLIC_ID = 'Rails gives the record no prefixed id'
const CREDENTIAL = 'credential'
const SIGN_IN = 'sign-in state'
const PARTIAL_TOTAL = 'step of the tax calculation, not an amount to show'
const LOCK = 'optimistic lock of the Ruby model'
const LEGACY_GEO = 'replaced by the ISO code'
const LEGACY = 'kept for upgrades from an earlier version'
const MANUAL = 'categories are filled by hand since Spree 6; see collections'
const UNUSED = 'nothing reads it'
const PERSONAL_DATA = 'personal data the API does not return'
const CHARGES = 'lets a payment provider charge the customer'
const JOB_PROGRESS = 'progress of a background job'
const OLD_SECRETS = 'may hold a secret until the upgrade encrypts it'
const CLIENT_SECRET = "holds the provider's client secret"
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
  spree_admin_users: {
    password_digest: CREDENTIAL,
    failed_attempts: SIGN_IN,
    locked_at: SIGN_IN,
    password_changed_at: SIGN_IN,
  },
  spree_api_keys: {
    token: CREDENTIAL,
    token_digest: CREDENTIAL,
    created_by_ip_address: PERSONAL_DATA,
  },
  spree_carts: {
    token: CREDENTIAL,
    lock_version: LOCK,
    completing_at: 'lock held while the cart becomes an order',
    last_ip_address: PERSONAL_DATA,
    taxable_adjustment_total: PARTIAL_TOTAL,
    non_taxable_adjustment_total: PARTIAL_TOTAL,
  },
  spree_categories: {
    children_count: COUNTER,
    products_count: COUNTER,
    taxonomy_id: LEGACY,
    automatic: MANUAL,
    rules_match_policy: MANUAL,
    sort_order: MANUAL,
    hide_from_nav: UNUSED,
  },
  spree_category_translations: {
    id: NO_PUBLIC_ID,
  },
  spree_channel_stock_locations: {
    id: NO_PUBLIC_ID,
  },
  spree_collection_translations: {
    id: NO_PUBLIC_ID,
  },
  spree_collections: {
    products_count: COUNTER,
  },
  spree_commission_rule_products: {
    id: NO_PUBLIC_ID,
  },
  spree_company_invitations: {
    token: CREDENTIAL,
  },
  spree_consent_records: {
    ip_address: PERSONAL_DATA,
    user_agent: PERSONAL_DATA,
  },
  spree_credit_cards: {
    address_id: LEGACY,
    gateway_payment_profile_id: CHARGES,
    gateway_customer_profile_id: CHARGES,
    fingerprint: CHARGES,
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
  spree_customer_group_users: {
    id: NO_PUBLIC_ID,
  },
  spree_customers: {
    password_digest: CREDENTIAL,
    failed_attempts: SIGN_IN,
    locked_at: SIGN_IN,
    password_changed_at: SIGN_IN,
  },
  spree_data_requests: {
    download_token: CREDENTIAL,
  },
  spree_delivery_method_rule_products: {
    id: NO_PUBLIC_ID,
  },
  spree_delivery_method_stock_locations: {
    id: NO_PUBLIC_ID,
  },
  spree_delivery_methods: {
    display_on: 'replaced by storefront_visible',
  },
  spree_delivery_origin_group_locations: {
    id: NO_PUBLIC_ID,
  },
  spree_delivery_zone_members: {
    country_id: LEGACY_GEO,
    state_id: LEGACY_GEO,
  },
  spree_digital_links: {
    token: CREDENTIAL,
  },
  spree_email_template_drafts: {
    lock_version: LOCK,
  },
  spree_fulfillment_items: {
    original_return_item_id: LEGACY,
  },
  spree_fulfillments: {
    taxable_adjustment_total: PARTIAL_TOTAL,
    non_taxable_adjustment_total: PARTIAL_TOTAL,
  },
  spree_gateway_customers: {
    profile_id: CHARGES,
  },
  spree_gift_cards: {
    code: 'whoever has it can spend the card',
  },
  spree_imports: {
    owner_type: LEGACY,
    owner_id: LEGACY,
    added_option_values_count: JOB_PROGRESS,
    completed_groups_count: JOB_PROGRESS,
    processing_groups_count: JOB_PROGRESS,
  },
  spree_integrations: {
    secret_preferences: CREDENTIAL,
    preferences: OLD_SECRETS,
  },
  spree_invitations: {
    token: CREDENTIAL,
  },
  spree_line_items: {
    taxable_adjustment_total: PARTIAL_TOTAL,
    non_taxable_adjustment_total: PARTIAL_TOTAL,
  },
  spree_market_countries: {
    id: NO_PUBLIC_ID,
    country_id: LEGACY_GEO,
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
  spree_newsletter_subscribers: {
    verification_token: CREDENTIAL,
  },
  spree_option_type_product_types: {
    id: NO_PUBLIC_ID,
  },
  spree_option_type_translations: {
    id: NO_PUBLIC_ID,
  },
  spree_option_value_translations: {
    id: NO_PUBLIC_ID,
  },
  spree_option_value_variants: {
    id: NO_PUBLIC_ID,
  },
  spree_order_groups: {
    token: CREDENTIAL,
  },
  spree_orders: {
    token: CREDENTIAL,
    lock_version: LOCK,
    channel: 'replaced by channel_id',
    last_ip_address: PERSONAL_DATA,
    signup_for_an_account: 'checkout form state',
    taxable_adjustment_total: PARTIAL_TOTAL,
    non_taxable_adjustment_total: PARTIAL_TOTAL,
  },
  spree_payment_methods: {
    secret_preferences: CREDENTIAL,
    preferences: OLD_SECRETS,
    settings: UNUSED,
    auto_capture: 'replaced by capture_method',
  },
  spree_payment_sessions: {
    customer_external_id: CHARGES,
    external_data: CLIENT_SECRET,
  },
  spree_payment_setup_sessions: {
    external_data: CLIENT_SECRET,
    external_client_secret: CREDENTIAL,
  },
  spree_payment_sources: {
    gateway_payment_profile_id: CHARGES,
    gateway_customer_profile_id: CHARGES,
  },
  spree_policy_translations: {
    id: NO_PUBLIC_ID,
  },
  spree_product_market_availabilities: {
    id: NO_PUBLIC_ID,
  },
  spree_product_option_types: {
    id: NO_PUBLIC_ID,
  },
  spree_product_promotion_rules: {
    id: NO_PUBLIC_ID,
  },
  spree_product_translations: {
    id: NO_PUBLIC_ID,
    meta_keywords: 'no longer translated; Rails reads the keywords from the product',
  },
  spree_product_type_categories: {
    id: NO_PUBLIC_ID,
  },
  spree_product_type_custom_field_definitions: {
    id: NO_PUBLIC_ID,
  },
  spree_product_type_translations: {
    id: NO_PUBLIC_ID,
  },
  spree_product_types: {
    products_count: COUNTER,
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
  spree_promotion_action_line_items: {
    id: NO_PUBLIC_ID,
  },
  spree_promotion_rule_categories: {
    id: NO_PUBLIC_ID,
  },
  spree_promotion_rule_collections: {
    id: NO_PUBLIC_ID,
  },
  spree_promotion_rule_users: {
    id: NO_PUBLIC_ID,
  },
  spree_promotion_rules: {
    user_id: LEGACY,
    product_group_id: LEGACY,
    code: UNUSED,
  },
  spree_promotions: {
    type: UNUSED,
  },
  spree_refunds: {
    reimbursement_id: LEGACY,
  },
  spree_returns: {
    refund_completion: JOB_PROGRESS,
  },
  spree_role_users: {
    id: NO_PUBLIC_ID,
  },
  spree_seller_requirement_custom_fields: {
    id: NO_PUBLIC_ID,
  },
  spree_seller_transfers: {
    earlier_refunds_pending: JOB_PROGRESS,
  },
  spree_seller_translations: {
    id: NO_PUBLIC_ID,
  },
  spree_stock_locations: {
    country_id: LEGACY_GEO,
    state_id: LEGACY_GEO,
  },
  spree_stock_movements: {
    originator_type: 'replaced by a column for each cause, such as fulfillment_id',
    originator_id: 'replaced by a column for each cause, such as fulfillment_id',
    action: UNUSED,
  },
  spree_store_credits: {
    category_id: LEGACY,
    type_id: LEGACY,
  },
  spree_store_translations: {
    id: NO_PUBLIC_ID,
  },
  spree_stores: {
    secret_preferences: CREDENTIAL,
    setup_token: CREDENTIAL,
    settings: UNUSED,
    checkout_zone_id: LEGACY,
    default_country_id: LEGACY_GEO,
    default: 'an installation has one store',
    seo_robots: UNUSED,
    storefront_custom_code_head: UNUSED,
    storefront_custom_code_body_start: UNUSED,
    storefront_custom_code_body_end: UNUSED,
  },
  spree_suppliers: {
    purchase_orders_count: COUNTER,
  },
  spree_tax_rates: {
    zone_id: LEGACY,
  },
  spree_variant_media: {
    id: NO_PUBLIC_ID,
  },
  spree_variants: {
    media_count: COUNTER,
    is_master: 'every variant is an ordinary one since Spree 6',
  },
  spree_webhook_deliveries: {
    payload: 'may hold a token or a gift card code from before Spree 6',
    response_body: 'may repeat a token or a gift card code of the request',
  },
  spree_webhook_endpoints: {
    secret_key: CREDENTIAL,
  },
  spree_wishlists: {
    token: CREDENTIAL,
  },
}

const ONE_OF_MANY = 'can be any of many kinds of record; read it from the record'
const USER_TYPE = 'the table in between also names the type of user; read it through that one'
const DELETED_LINK = 'the row in between may be deleted; read it through that one'
const FILTERED_FIELDS = 'filter customFields on its definition'

/** The associations of covered tables that have no relation, and why. */
export const relationsLeftOut: Record<string, string> = {
  'spree_custom_fields.resource': ONE_OF_MANY,
  'spree_external_references.resource': ONE_OF_MANY,
  'spree_admin_users.spree_roles': USER_TYPE,
  'spree_customers.spree_roles': USER_TYPE,
  'spree_roles.admin_users': USER_TYPE,
  'spree_roles.users': USER_TYPE,
  'spree_sellers.users': USER_TYPE,
  'spree_stores.users': USER_TYPE,
  'spree_customer_groups.customers': USER_TYPE,
  'spree_customers.customer_groups': USER_TYPE,
  'spree_commission_rules.products': DELETED_LINK,
  'spree_orders.post_sale_tax_lines': 'filter taxLines',
  'spree_payments.offsets': 'replaced by refunds',
  'spree_products.legacy_product_publications': 'the same as productPublications',
  'spree_stock_levels.active_stock_reservations':
    'compares with the current time; filter stockReservations',
  'spree_stock_movements.originator': 'replaced by a relation for each cause, such as fulfillment',
  storefront_custom_fields: FILTERED_FIELDS,
  storefront_writable_custom_fields: FILTERED_FIELDS,
  translatable_custom_fields: FILTERED_FIELDS,
}
