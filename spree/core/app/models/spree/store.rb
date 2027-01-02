# frozen_string_literal: true

require 'uri'

module Spree
  class Store < Spree.base_class
    has_prefix_id :store # Spree-specific: store

    include FriendlyId
    include Spree::TranslatableResource

    # The store itself is settings — see Admin::StoreController.
    def self.translation_write_permission
      'write_settings'
    end

    include Spree::HasCustomFields
    include Spree::Metadata
    include Spree::Stores::Setup
    include Spree::Stores::Markets
    include Spree::Stores::Channels
    include Spree::Stores::EmailBranding
    include Spree::StoreDataSources
    include Spree::Security::Stores if defined?(Spree::Security::Stores)
    include Spree::UserManagement
    include Spree::OrderRouting::HasStrategyPreference
    include Spree::CaptureMethod
    include Spree::Stores::SigningKey

    #
    # Magic methods
    #
    acts_as_paranoid
    friendly_id :code, use: [:slugged], slug_column: :code, routes: :normal

    # Headless storefronts cache the store's name, SEO fields and logo, and
    # expire them on `store.updated`. An installation runs one store, which is
    # never created or deleted while live, so those events are left out.
    publishes_lifecycle_events only: [:update]

    #
    # Translations
    #
    TRANSLATABLE_FIELDS = %i[name meta_description meta_keywords seo_title customer_support_email
                             address contact_phone].freeze
    translates(*TRANSLATABLE_FIELDS, column_fallback: Spree.mobility_column_fallback)
    self::Translation.class_eval do
      acts_as_paranoid
      # deleted translation values still need to be accessible - remove deleted_at scope
      default_scope { unscope(where: :deleted_at) }

      # Mobility deletes a row once its last value is cleared. The soft delete
      # stamps only `deleted_at`, and the row stays readable, so the cleared
      # values have to be written too or the old translation keeps showing.
      before_destroy { update_columns(changes_to_save.transform_values(&:last)) if has_changes_to_save? }
    end

    #
    # Preferences
    #
    UNIT_SYSTEMS = %w[metric imperial].freeze

    # general preferences
    preference :admin_locale, :string, format: :locale, parse_on_set: ->(value) { Spree::Locales.listed(value) || value.presence }
    preference :timezone, :string, format: :timezone, default: Spree::TimeZones.normalize(Time.zone.name),
                                   parse_on_set: ->(value) { Spree::TimeZones.normalize(value) }
    preference :weight_unit, :string, default: 'lb', choices: -> { Spree::Variant::WEIGHT_UNITS }
    preference :unit_system, :string, default: 'imperial', choices: -> { UNIT_SYSTEMS }
    # Anonymous identifier of this installation, kept on the default store
    # (see Spree.install_id). Written by Spree, never by the operator.
    preference :install_id, :string, internal: true, nullable: true
    # email preferences
    preference :send_consumer_transactional_emails, :boolean, default: true
    # Sellers are a different audience from shoppers, with their own reasons to
    # be silenced — a marketplace fronting its own seller comms turns these off
    # without also stopping customer receipts.
    preference :send_seller_transactional_emails, :boolean, default: true
    # Invoices (docs/plans/6.1-invoices-and-receipts.md): how long after
    # payment a buyer may ask for an invoice, and whether a new invoice is
    # emailed to them. A store whose own system already emails invoices turns
    # the second off.
    preference :invoice_request_window_days, :integer, default: 90
    preference :send_invoice_email, :boolean, default: true
    # Issues a receipt or an invoice when an order is paid, the invoice a
    # buyer asks for, and a credit note on a refund. Off by default: a store
    # fills in its business entity's legal details first.
    preference :auto_issue_invoices, :boolean, default: false
    # Marketplace preferences
    #
    # VAT on the commission itself, as a fraction, when neither the rate nor
    # the tax provider names one. Zero by default: a marketplace outside the EU
    # charges no tax on its fee, and inventing one would overcharge sellers.
    preference :default_commission_tax_rate, :decimal, default: 0
    # Admit a seller the moment they finish the checklist, without waiting for
    # anyone to look at them. Off by default: a marketplace decides who trades
    # under its name, and letting that happen by omission is the wrong
    # default for the operator who never thought about it.
    preference :auto_approve_sellers, :boolean, default: false
    # Put a seller's product on sale the moment they submit it. Off for the
    # same reason as auto_approve_sellers: what the marketplace lists is what
    # it vouches for.
    preference :auto_approve_seller_products, :boolean, default: false
    # Let sellers attach downloadable files to their own products. Off for the
    # same reason again: a file a buyer downloads under the marketplace's name
    # is something the marketplace vouches for, and that should be a choice.
    preference :seller_digital_assets_enabled, :boolean, default: false
    # What a seller's file may be, checked against the file's own signature
    # rather than its name. An entry names one type or, with `*` as the
    # subtype, a whole family. The operator's own uploads are not restricted.
    preference :seller_digital_asset_content_types, :array, of: :string,
                                                            default: Spree::DigitalAsset::DEFAULT_SELLER_CONTENT_TYPES
    # A typo here would refuse every seller upload with a message about the
    # file, so the list is checked for the type/subtype shape when written.
    validate :seller_digital_asset_content_types_are_media_types
    # A file added to or replaced on a seller's product already on sale sends
    # the product back to review, so an approved listing cannot change what it
    # delivers without anyone looking. Moot when seller products auto-approve.
    preference :review_seller_digital_asset_changes, :boolean, default: true
    # Whether approved sellers may add to the marketplace's shared option
    # list: nothing (`none`), values of existing types (`values`), or new
    # types too (`types_and_values`). Sellers only ever add, never change.
    preference :seller_option_additions, :string, default: 'none', choices: -> { Spree::OptionType::SELLER_ADDITION_LEVELS }
    # Who pays this store's sellers. Blank means core's record-only provider,
    # so a marketplace that has connected nothing still keeps a correct ledger
    # and settles by hand.
    preference :payout_provider, :string, default: nil,
                                          parse_on_set: ->(value) { Spree::ApiTyped.class_name_for(Spree.payout_providers, value) }
    # Refused at write time rather than silently falling back at read time: an
    # operator who mistypes a provider would otherwise get a bookkeeping-only
    # ledger and no indication anywhere that their choice was ignored.
    validates :preferred_payout_provider,
              inclusion: { in: ->(_store) { Spree.payout_providers.map(&:to_s) } }, allow_blank: true
    # A provider that cannot serve this store today (Stripe Connect with two
    # Stripe accounts active) is refused when chosen, not discovered when the
    # first seller is paid.
    validate :payout_provider_must_be_available, if: :preferred_payout_provider_changed?
    # How often sellers are settled, unless one carries its own schedule.
    # Monthly by default because it is the interval that needs least of an
    # operator paying by hand, which is what the built-in provider expects.
    preference :default_payouts_schedule_interval, :string, default: 'monthly', choices: -> { Spree::Seller::PAYOUT_INTERVALS }
    validates :preferred_default_payouts_schedule_interval,
              inclusion: { in: Spree::Seller::PAYOUT_INTERVALS }, allow_blank: true
    # What a seller's balance must reach before a settlement is worth sending;
    # below it the balance carries to the next period. Zero pays whatever is
    # owed, which is right for a provider that moves money for free.
    preference :default_minimum_payout_amount, :money, default: 0
    # Checkout preferences
    # Store-level fallback for the channel-owned `guest_checkout` preference
    # (see Spree::Channel::Gating). Retained so existing accessors keep working.
    preference :guest_checkout, :boolean, default: true
    # Store-level fallback for the channel-owned `storefront_access` posture.
    preference :storefront_access, :string, default: 'public', choices: -> { Spree::Channel::Gating::STOREFRONT_ACCESS }
    # Whether customers may register a company on the storefront. Off by
    # default: most stores sell to consumers.
    preference :company_registration, :boolean, default: false
    # Whether a company a customer registers on the storefront may trade right
    # away. When off it waits as +pending+ until staff approve it.
    preference :auto_approve_companies, :boolean, default: false
    # Whether customers have to confirm their email address before they can
    # sign in. Applies to the accounts created since it was turned on. A
    # company a customer registers needs a confirmed address whatever this says.
    preference :require_customer_email_confirmation, :boolean, default: false
    # When it was turned on. Written by the store itself, never by the API.
    preference :customer_email_confirmation_required_since, :string
    # Whether the storefront shows who sells each product: a seller directory,
    # seller profiles and "Sold by" links. Display only: selling, splitting
    # orders and paying sellers work either way.
    preference :seller_pages, :boolean, default: false
    # Canonical storefront origin used in customer-facing emails and links,
    # e.g. "https://myshop.com" — see #storefront_url for the fallback chain.
    preference :storefront_url, :string, format: :url
    preference :special_instructions_enabled, :boolean, default: false
    # Advertises a confirm/review step for every checkout, even when no
    # payment method asks for one. Payment methods that require confirmation
    # get it regardless of this setting.
    preference :always_include_confirm_step, :boolean, default: false
    preference :stock_reservation_ttl_minutes, :integer, default: 10
    # Store-wide default for when a customer is charged rather than only
    # authorized. A payment method's own capture_method wins when set.
    # See Spree::CaptureMethod.
    preference :capture_method, :string, default: Spree::CaptureMethod::DEFAULT_CAPTURE_METHOD,
                                       choices: -> { Spree::CaptureMethod::CAPTURE_METHODS }
    preference :stock_reservations_enabled, :boolean, default: true
    # Which address a sale's tax is computed against. Stores selling where tax
    # follows the destination keep this on; billing-address jurisdictions turn
    # it off.
    preference :tax_using_ship_address, :boolean, default: true
    # Where prices and stock levels come from. 'internal' is Spree's own
    # catalog and stock records; a connector gem registers others.
    preference :pricing_provider, :string, default: 'internal'
    preference :inventory_provider, :string, default: 'internal'
    # What happens when an external source cannot be reached.
    preference :pricing_provider_failure_policy, :string,
               default: Spree::ProviderFailurePolicy::DEFAULT_PRICING_POLICY, choices: -> { Spree::ProviderFailurePolicy::VALUES }
    preference :inventory_provider_failure_policy, :string,
               default: Spree::ProviderFailurePolicy::DEFAULT_INVENTORY_POLICY, choices: -> { Spree::ProviderFailurePolicy::VALUES }
    # Catalog preferences
    preference :track_inventory_levels, :boolean, default: true
    # On-hand quantity at or below which a tracked variant counts as running
    # low on the home screen. 0 turns the warning off.
    preference :low_stock_threshold, :integer, default: 5
    # How long a cart must sit untouched before it counts as abandoned, in the
    # reports and the back office's carts list (see #abandoned_cart_cutoff).
    # Deliberately shorter than the cart-expiry reaper's windows: that job
    # decides when a cart is deleted, this decides when a merchant should
    # chase it.
    preference :abandoned_cart_after_hours, :integer, default: 24
    preference :show_products_without_price, :boolean, default: false
    preference :disable_sku_validation, :boolean, default: false
    # Records price changes so the storefront can show the lowest price of the
    # last 30 days, as the EU Omnibus Directive requires.
    preference :track_price_history, :boolean, default: true
    # How long recorded prices are kept. 30 days is what the Omnibus Directive
    # asks a shop to be able to show; a longer window is a merchant's own
    # evidentiary choice.
    preference :price_history_retention_days, :integer, default: 30
    # Address preferences
    preference :company_field_enabled, :boolean, default: false
    # Showing the company field and requiring it are separate decisions: a
    # B2B store collects it from everyone, a mixed store only offers it.
    preference :address_requires_company, :boolean, default: false
    preference :address_requires_phone, :boolean, default: false
    MEDIA_TYPE_FORMAT = %r{\A[a-z0-9][a-z0-9!#$&^_.+-]*/[a-z0-9][a-z0-9!#$&^_.+*-]*\z}i

    # digital assets preferences
    preference :limit_digital_download_count, :boolean, default: true
    preference :limit_digital_download_days, :boolean, default: true
    preference :digital_asset_authorized_clicks, :integer, default: 5
    preference :digital_asset_authorized_days, :integer, default: 7
    preference :digital_asset_link_expire_time, :integer, default: 300
    # How long a gift card bought on the storefront stays spendable, in days.
    # Nil means it never expires, which is the law in several markets.
    preference :gift_card_default_validity_days, :integer, default: nil, nullable: true
    # Class name of the Spree::OrderRouting::Strategy::Base subclass that
    # decides which StockLocation fulfills which items.
    preference :order_routing_strategy, :string, default: 'Spree::OrderRouting::Strategy::Rules',
                                                 parse_on_set: ->(value) { Spree::ApiTyped.class_name_for(Spree.order_routing.strategies, value) }

    # Document numbering (docs/plans/6.0-document-numbers.md). The format
    # applies to every numbered document; prefix, suffix and starting value
    # are order-only — other document types keep their code-level prefixes.
    # Changes affect future numbers only; existing numbers are permanent.
    preference :document_number_format, :string, default: 'sequential', choices: -> { Spree::NumberGenerators::Registry::FORMATS.keys }
    preference :order_number_prefix, :string, default: 'R'
    preference :order_number_suffix, :string, default: ''
    preference :order_number_sequence_start, :integer, default: 1001

    # The settings the API reads and writes under their plain names.
    exposes_preferences :admin_locale, :timezone, :storefront_url, :weight_unit, :unit_system, :storefront_access, :guest_checkout,
                        :company_registration, :auto_approve_companies, :require_customer_email_confirmation,
                        :seller_pages, :always_include_confirm_step, :company_field_enabled, :address_requires_company,
                        :address_requires_phone, :capture_method, :track_inventory_levels, :stock_reservations_enabled,
                        :low_stock_threshold, :tax_using_ship_address, :track_price_history,
                        :show_products_without_price, :disable_sku_validation, :order_routing_strategy,
                        :pricing_provider, :inventory_provider, :pricing_provider_failure_policy,
                        :inventory_provider_failure_policy, :payout_provider, :default_payouts_schedule_interval,
                        :default_minimum_payout_amount, :auto_approve_sellers, :auto_approve_seller_products,
                        :seller_digital_assets_enabled, :seller_digital_asset_content_types,
                        :review_seller_digital_asset_changes, :seller_option_additions, :send_seller_transactional_emails,
                        :default_commission_tax_rate, :document_number_format,
                        :order_number_prefix, :order_number_suffix, :order_number_sequence_start,
                        :limit_digital_download_count, :digital_asset_authorized_clicks,
                        :limit_digital_download_days, :digital_asset_authorized_days, :gift_card_default_validity_days,
                        :send_consumer_transactional_emails, :email_accent_color, :email_background_color,
                        :email_card_color, :email_text_color, :email_heading_color, :email_font,
                        :invoice_request_window_days, :send_invoice_email, :auto_issue_invoices

    #
    # Associations
    #
    has_many :carts, class_name: 'Spree::Cart', inverse_of: :store, dependent: :destroy
    has_many :orders, class_name: 'Spree::Order'
    has_many :invoices, class_name: 'Spree::Invoice', dependent: :restrict_with_error
    has_many :invoice_requests, class_name: 'Spree::InvoiceRequest', dependent: :destroy
    has_many :order_documents, class_name: 'Spree::OrderDocument', dependent: :destroy
    has_many :order_groups, class_name: 'Spree::OrderGroup'
    # Not destroyed with the store: a customer is erased through
    # Spree::Customers::Anonymize, and one with orders refuses to be destroyed.
    has_many :customers, class_name: "::#{Spree.customer_class}", dependent: nil, inverse_of: :store
    has_many :saved_reports, class_name: 'Spree::SavedReport', dependent: :destroy
    has_many :line_items, through: :orders, class_name: 'Spree::LineItem'
    has_many :digital_links, through: :line_items, class_name: 'Spree::DigitalLink'
    has_many :fulfillments, through: :orders, class_name: 'Spree::Fulfillment'
    has_many :shipments, through: :orders, class_name: 'Spree::Fulfillment', source: :fulfillments, deprecated: true
    has_many :payments, through: :orders, class_name: 'Spree::Payment'
    has_many :returns, class_name: 'Spree::Return', inverse_of: :store
    has_many :shipping_labels, class_name: 'Spree::ShippingLabel', inverse_of: :store
    has_many :deliveries, class_name: 'Spree::Delivery', inverse_of: :store
    has_many :exchanges, class_name: 'Spree::Exchange', inverse_of: :store
    has_many :claims, class_name: 'Spree::Claim', inverse_of: :store
    has_many :return_reasons, class_name: 'Spree::ReturnReason', inverse_of: :store, dependent: :destroy
    has_many :claim_reasons, class_name: 'Spree::ClaimReason', inverse_of: :store, dependent: :destroy
    has_many :refund_reasons, class_name: 'Spree::RefundReason', inverse_of: :store, dependent: :destroy
    has_many :order_cancellation_reasons, class_name: 'Spree::OrderCancellationReason', inverse_of: :store, dependent: :destroy
    has_many :tax_exemption_reasons, class_name: 'Spree::TaxExemptionReason', inverse_of: :store, dependent: :destroy

    # :nullify (not :destroy) — clearing the collection must not cascade into
    # Promotion#not_used? / payment records; orphaned rows are detached, not deleted.
    has_many :payment_methods, class_name: 'Spree::PaymentMethod', dependent: :nullify

    has_many :products, class_name: 'Spree::Product', dependent: :nullify
    # The media library: every file uploaded to this store, whether or not it
    # has been placed on a product yet.
    has_many :media, class_name: 'Spree::Media', dependent: :destroy_async
    has_many :product_publications, through: :channels, source: :publications, class_name: 'Spree::ProductPublication'
    has_many :variants, through: :products, class_name: 'Spree::Variant', source: :variants
    has_many :stock_levels, through: :variants, class_name: 'Spree::StockLevel'
    has_many :prices, through: :variants, class_name: 'Spree::Price'
    has_many :price_lists, class_name: 'Spree::PriceList', inverse_of: :store
    has_many :fulfillment_items, through: :variants, class_name: 'Spree::FulfillmentItem'
    has_many :inventory_units, through: :variants, class_name: 'Spree::FulfillmentItem', source: :fulfillment_items, deprecated: true
    has_many :option_value_variants, through: :variants, class_name: 'Spree::OptionValueVariant'
    # Detached like products, which their values are attached to, rather than deleted.
    has_many :option_types, class_name: 'Spree::OptionType', dependent: :nullify, inverse_of: :store
    has_many :option_values, through: :option_types, class_name: 'Spree::OptionValue'

    has_many :store_credits, class_name: 'Spree::StoreCredit'
    has_many :store_credit_events, through: :store_credits, class_name: 'Spree::StoreCreditEvent'

    # @deprecated Taxonomy is data-only in 6.0 and dropped in 6.3; use #categories.
    has_many :taxonomies, class_name: 'Spree::Taxonomy', deprecated: true
    has_many :categories, class_name: 'Spree::Category'
    has_many :collections, class_name: 'Spree::Collection', dependent: :destroy_async

    # restrict, not destroy — a type in use is refused deletion, so wiping a
    # store's types out from under its products would contradict that guard.
    has_many :product_types, class_name: 'Spree::ProductType', dependent: :restrict_with_error

    # The store's custom-field schema. Destroying a definition takes its values
    # with it, which is a large fan-out on a busy store, so it runs in a job.
    has_many :custom_field_definitions, class_name: 'Spree::CustomFieldDefinition',
             inverse_of: :store, dependent: :destroy_async

    # @deprecated Use #categories; removed in 6.3.
    def taxons
      Spree::Deprecation.warn('Spree::Store#taxons is deprecated and will be removed in Spree 6.3. Use #categories instead.')
      categories
    end

    def taxons=(value)
      Spree::Deprecation.warn('Spree::Store#taxons= is deprecated and will be removed in Spree 6.3. Use #categories= instead.')
      self.categories = value
    end

    # @deprecated Use {#stock_levels}; removed in 6.3.
    def stock_items
      Spree::Deprecation.warn('Spree::Store#stock_items is deprecated and will be removed in Spree 6.3. Use #stock_levels instead.')
      stock_levels
    end

    has_many :delivery_zones, class_name: 'Spree::DeliveryZone', dependent: :destroy
    has_many :delivery_methods, class_name: 'Spree::DeliveryMethod', dependent: :nullify
    has_many :delivery_profiles, class_name: 'Spree::DeliveryProfile', dependent: :destroy
    has_many :delivery_origin_groups, through: :delivery_profiles, class_name: 'Spree::DeliveryOriginGroup'

    # @return [Spree::DeliveryProfile, nil]
    def default_delivery_profile
      Spree::DeliveryProfile.default_for(self)
    end
    has_many :stock_locations, class_name: 'Spree::StockLocation', dependent: :nullify

    # The store's packaging vocabulary. The default row is the box it usually
    # ships in — the tare and dimensions every parcel quote is built on, read
    # through an association so it is loaded once per store rather than once
    # per package quoted.
    has_many :package_types, class_name: 'Spree::PackageType', dependent: :destroy, inverse_of: :store
    # The marketplace's own default box. A seller's default is read through
    # the seller (docs/plans/6.0-seller-package-types.md) — without the
    # `seller_id` filter this would answer with whichever owner's row loaded
    # first.
    has_one :default_package_type, -> { where(default: true, seller_id: nil) },
            class_name: 'Spree::PackageType', inverse_of: :store
    # Inventory operations (docs/plans/6.0-inventory-operations.md). Transfers
    # carry their own store rather than borrowing the destination warehouse's,
    # so the admin endpoint has a scope to fetch through.
    has_many :stock_transfers, class_name: 'Spree::StockTransfer', dependent: :destroy_async, inverse_of: :store
    # Purchase orders are declared before suppliers, and both cascade in the
    # same transaction: a supplier refuses to be destroyed while a purchase
    # order names it (`restrict_with_error`), so tearing a store down has to
    # reach the orders first. `destroy_async` on either side would break that
    # ordering and leave the suppliers behind.
    has_many :purchase_orders, class_name: 'Spree::PurchaseOrder', dependent: :destroy, inverse_of: :store
    has_many :suppliers, class_name: 'Spree::Supplier', dependent: :destroy, inverse_of: :store
    has_many :promotions, class_name: 'Spree::Promotion', dependent: :nullify

    has_many :tax_categories, class_name: 'Spree::TaxCategory', dependent: :destroy, inverse_of: :store
    has_many :tax_rates, class_name: 'Spree::TaxRate', dependent: :destroy, inverse_of: :store

    has_many :sellers, class_name: 'Spree::Seller', dependent: :destroy, inverse_of: :store
    has_many :commission_rates, class_name: 'Spree::CommissionRate', dependent: :destroy, inverse_of: :store
    # What this marketplace asks of a seller before it will let them trade.
    has_many :seller_requirements, -> { order(:position, :id) }, class_name: 'Spree::SellerRequirement',
                                                                dependent: :destroy, inverse_of: :store

    has_many :wishlists, class_name: 'Spree::Wishlist'

    has_many :data_feeds, class_name: 'Spree::DataFeed'

    # Countries are reference data, so this is a plain writer over the stored
    # code. Reading goes through Spree::Stores::Markets#default_country, which
    # prefers the default market's country when the store has markets.
    def default_country=(value)
      self[:default_country_code] = value&.iso
    end

    has_many :exports, class_name: 'Spree::Export'

    has_many :integrations, class_name: 'Spree::Integration'

    has_many :gift_cards, class_name: 'Spree::GiftCard', dependent: :destroy

    has_many :policies, class_name: 'Spree::Policy', dependent: :destroy, as: :owner

    has_many :webhook_endpoints, class_name: 'Spree::WebhookEndpoint', dependent: :destroy, inverse_of: :store
    has_many :email_templates, class_name: 'Spree::EmailTemplate', dependent: :destroy, inverse_of: :store
    has_many :email_template_drafts, class_name: 'Spree::EmailTemplateDraft', dependent: :destroy, inverse_of: :store
    has_many :webhook_deliveries, through: :webhook_endpoints, class_name: 'Spree::WebhookDelivery'

    has_many :channels, class_name: 'Spree::Channel', dependent: :destroy
    has_many :order_routing_rules, through: :channels, class_name: 'Spree::OrderRoutingRule'

    has_many :customer_groups, class_name: 'Spree::CustomerGroup', dependent: :destroy, inverse_of: :store

    has_many :companies, class_name: 'Spree::Company', dependent: :destroy, inverse_of: :store
    has_many :external_references, class_name: 'Spree::ExternalReference', dependent: :destroy, inverse_of: :store
    has_many :catalogs, class_name: 'Spree::Catalog', dependent: :destroy, inverse_of: :store

    has_many :api_keys, class_name: 'Spree::ApiKey', dependent: :destroy
    # Registered ones only: a client read from its metadata document serves
    # every store, so it must outlive this one.
    has_many :oauth_applications, -> { registered }, class_name: 'Spree::OauthApplication', dependent: :destroy, inverse_of: :store
    has_many :allowed_origins, class_name: 'Spree::AllowedOrigin', dependent: :destroy

    #
    # Validations
    #
    with_options presence: true do
      validates :name, :url, :mail_from_address, :code
    end
    validates :preferred_seller_option_additions, inclusion: { in: Spree::OptionType::SELLER_ADDITION_LEVELS }
    validates :preferred_digital_asset_authorized_clicks, numericality: { only_integer: true, greater_than: 0 }
    validates :preferred_digital_asset_authorized_days, numericality: { only_integer: true, greater_than: 0 }
    validates :preferred_gift_card_default_validity_days, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
    # Sized for starting a transfer, not for keeping the file reachable — the
    # signed URL it governs is a bearer credential.
    validates :preferred_digital_asset_link_expire_time,
              numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 1.hour.to_i }
    validates :preferred_stock_reservation_ttl_minutes, numericality: { only_integer: true, greater_than: 0 }
    validates :preferred_low_stock_threshold, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
    validates :preferred_invoice_request_window_days, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
    validates :preferred_abandoned_cart_after_hours, numericality: { only_integer: true, greater_than: 0 }
    # A fraction, not a percentage: 0.21 is 21%. Bounded because the value is
    # multiplied straight into what a seller is charged, so a negative would
    # credit them and a figure above 1 would bill more tax than fee.
    validates :preferred_default_commission_tax_rate,
              numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 1 }
    validates :preferred_storefront_access, inclusion: { in: Spree::Channel::Gating::STOREFRONT_ACCESS }
    # Blank falls back to the defaults where they are read, so a store saved
    # with one before these checks existed stays savable.
    validates :preferred_unit_system, inclusion: { in: UNIT_SYSTEMS }, allow_blank: true
    validates :preferred_weight_unit, inclusion: { in: Spree::Variant::WEIGHT_UNITS }, allow_blank: true
    validates :preferred_document_number_format,
              inclusion: { in: Spree::NumberGenerators::Registry::FORMATS.keys }
    validates :preferred_order_number_sequence_start,
              numericality: { only_integer: true, greater_than: 0 }
    validates :preferred_order_number_prefix, :preferred_order_number_suffix,
              length: { maximum: 10 },
              format: { with: /\A[A-Z0-9#-]*\z/,
                        message: :invalid_document_number_affix }
    validates :preferred_capture_method, inclusion: { in: Spree::CaptureMethod::CAPTURE_METHODS }
    validate :preferred_storefront_url_is_an_origin
    validate :preferred_admin_locale_is_listed
    validate :preferred_timezone_is_a_time_zone
    validate :order_number_sequence_start_unchanged_after_first_number, on: :update
    validates :mail_from_address, email: { allow_blank: false }
    validates :customer_support_email, email: { allow_blank: true }
    # Storefronts render these as links, so only a handle, a scheme-less address
    # or an http(s) URL is accepted, never another scheme, a space or an invisible
    # character. Ruby's \s is ASCII-only, hence the Unicode classes.
    # Checked only when the value changes, so a value saved before this rule
    # does not block saving the store's other settings.
    SOCIAL_FIELDS = %i[facebook twitter instagram].freeze
    SOCIAL_FIELD_FORMAT = %r{
      \A(?!(?:.*/)?\.\.(?:/|\z))                                   # no ".." path segment
      (?:
        https?://[\p{L}\p{N}.-]+(?::\d{1,5})?                      # a web address: a host (no userinfo) and an optional port
        (?:[/?\#][^[:space:][:cntrl:]\p{Cf}]*)?                    # then a path, query or fragment
      | (?://[\p{L}\p{N}.-]+(?::\d{1,5})?                          # a protocol-relative host, where a port is unambiguous
        | @?[\p{L}\p{N}_.-]*[\p{L}\p{N}_][\p{L}\p{N}_.-]*)          # or a handle or bare host, never "name:"
        (?:/[^[:space:][:cntrl:]\p{Cf}]*)?                         # and an optional path
      )\z
    }xi
    normalizes(*SOCIAL_FIELDS, with: ->(value) { value.strip.presence })
    SOCIAL_FIELDS.each do |field|
      validates field, format: { with: SOCIAL_FIELD_FORMAT }, allow_blank: true, if: :"will_save_change_to_#{field}?"
    end
    # FIXME: we should remove this condition in v5
    if !ENV['SPREE_DISABLE_DB_CONNECTION'] &&
       connected? &&
       table_exists? &&
       connection.column_exists?(:spree_stores, :new_order_notifications_email)
      validates :new_order_notifications_email, email: { allow_blank: true }
    end
    validates :mailer_logo, content_type: Rails.application.config.active_storage.web_image_content_types

    #
    # Attachments
    #
    has_one_attached :logo, service: Spree.public_storage_service_name
    has_one_attached :mailer_logo, service: Spree.public_storage_service_name
    signed_id_attachments :logo, :mailer_logo

    # First-run setup credential (docs/plans/6.0-store-context-and-first-run-setup.md):
    # printed by the installer, only consulted by the setup endpoint while no
    # admin user exists, cleared when setup completes. Plaintext at rest —
    # same posture as invitation tokens, and only meaningful while the
    # database holds nothing but seed data.
    has_secure_token :setup_token

    # Link that claims this installation: the dashboard's first-run setup
    # screen with the store's token.
    # @return [String, nil] nil when no token is outstanding
    def setup_url
      return if setup_token.blank?

      "#{Spree::Stores::DashboardUrl.call(store: self)}/setup?token=#{setup_token}"
    end

    #
    # Callbacks
    before_validation :set_default_code, on: :create
    before_validation :normalize_preferred_storefront_url
    before_save :ensure_default_exists_and_is_unique
    before_save :set_install_id
    before_save :set_customer_email_confirmation_start
    after_create :create_default_policies
    after_create :create_default_delivery_profile

    #
    # Scopes
    #
    default_scope { order(created_at: :asc) }

    #
    # Delegations
    #

    def self.current(_url = nil)
      Spree::Current.store
    end

    # @return [Spree::Store, nil] the store flagged as default, if one exists
    def self.default
      where(default: true).first
    end

    def self.available_locales
      Spree::Store.default&.supported_locales_list || []
    end

    # Whether the store asks this customer to confirm their email address
    # before they sign in. Accounts older than the setting are left alone, so
    # turning it on locks nobody out.
    #
    # @param customer [Spree.customer_class]
    # @return [Boolean]
    def requires_email_confirmation_for?(customer)
      return false unless preferred_require_customer_email_confirmation

      since = preferred_customer_email_confirmation_required_since
      since.blank? || customer.created_at.nil? || customer.created_at >= Time.iso8601(since)
    end

    # Resolves the store's default channel via the +default+ boolean column
    # so promoting another channel in the admin takes effect immediately.
    # Falls back to the first active channel only for malformed data with no
    # flagged default.
    # @return [Spree::Channel, nil]
    def default_channel
      channels.default.first || channels.active.first
    end

    # Sets the stored code and seeds the country for the default market created
    # on store creation. Reading goes through Spree::Stores::Markets, which
    # prefers the default market's country once the store has markets.
    def default_country_code=(code)
      return if code.blank?

      country = Spree::Country.by_iso(code)
      return if country.nil?

      self[:default_country_code] = country.iso
      @default_country_for_market = country
    end

    # @deprecated Use +default_country_code=+. Removed in 6.3.
    def default_country_iso=(code)
      Spree::Deprecation.warn(
        'Spree::Store#default_country_iso= is deprecated and will be removed in Spree 6.3. Use #default_country_code= instead.'
      )
      self.default_country_code = code
    end

    def unique_name
      @unique_name ||= "#{name} (#{code})"
    end

    # The instant an incomplete cart must have been untouched since to count
    # as abandoned at +time+. The reports and the back office's carts list
    # both read it, so they agree.
    #
    # @param time [Time]
    # @return [Time]
    def abandoned_cart_cutoff(time = Time.current)
      time - preferred_abandoned_cart_after_hours.to_i.hours
    end

    # Who pays this store's sellers, ready to be asked.
    #
    # Who moves money to this store's sellers.
    #
    # Memoized per record, and cleared on reload — `reload` leaves plain
    # instance variables alone, so without that a provider holding its own
    # cache (Stripe's account lookups do) would answer from a snapshot taken
    # arbitrarily long ago, and an operator changing the setting would not be
    # picked up by a store object already in hand.
    #
    # @return [Spree::PayoutProvider::Base]
    def payout_provider_instance
      resolved = payout_provider_class
      # Keyed by the class it was built from, so changing the setting on a
      # store already in hand cannot keep answering with the old provider —
      # which would route real money through whoever was configured before.
      if @payout_provider_instance.nil? || @payout_provider_instance.class != resolved
        @payout_provider_instance = resolved.new
      end

      @payout_provider_instance
    end

    def reload(*)
      @payout_provider_instance = nil
      @supported_currencies_list = @supported_locales_list = @supported_locales = @has_markets = nil
      super
    end

    # The class alone, for the questions that are about the provider rather
    # than about a movement — there is no need to build one to ask what it
    # requires.
    #
    # @return [Class]
    def payout_provider_class
      # A name no longer in the registry — a typo, or a gem since removed —
      # would otherwise raise inside a subscriber on every fulfillment and stop
      # the ledger recording anything. The built-in provider keeps the books
      # until an operator fixes the setting.
      Spree::ApiTyped.registered_class(Spree.payout_providers, preferred_payout_provider) ||
        Spree.default_payout_provider.to_s.constantize
    end

    def formatted_url
      @formatted_url ||= begin
        clean_url = url.to_s.sub(%r{^https?://}, '').split(':').first

        if Rails.env.development? || Rails.env.test?
          scheme = Rails.application.routes.default_url_options[:protocol] || :http
          port = Rails.application.routes.default_url_options[:port].presence || (Rails.env.development? ? 3000 : nil)

          if scheme.to_sym == :https
            URI::HTTPS.build(
              host: clean_url,
              port: port
            ).to_s
          else
            URI::HTTP.build(
              host: clean_url,
              port: port
            ).to_s
          end
        else
          URI::HTTPS.build(
            host: clean_url
          ).to_s
        end
      end
    end

    def url_or_custom_domain
      url
    end

    def formatted_url_or_custom_domain
      formatted_url
    end

    # Returns the storefront origin URL for use in customer-facing emails and links.
    # Replaces the plain `storefront_url` reader `exposes_preferences` defines.
    # Uses the `storefront_url` preference when set, then the oldest non-loopback
    # allowed origin (the `http://localhost` origin seeded on install must never
    # leak into customer emails), otherwise falls back to formatted_url.
    #
    # @return [String] e.g. "https://myshop.com"
    def storefront_url
      preferred_storefront_url.presence ||
        allowed_origins.order(:created_at).reject(&:loopback?).first&.origin ||
        formatted_url
    end

    # The store's active integrations. Through {Spree::Current} for the
    # request's own store, so every lookup in a request shares one query.
    #
    # @return [Array<Spree::Integration>]
    def active_integrations
      return Spree::Current.integrations if id == Spree::Current.store&.id

      integrations.active.registered.to_a
    end

    # Whether Spree sends this customer email for the store: customer emails
    # are on and no active integration sends it instead
    # ({Spree::Integration#replaced_customer_emails}).
    #
    # @param template_key [String] e.g. "spree/order_mailer/confirm_email"
    # @return [Boolean]
    def sends_customer_email?(template_key)
      prefers_send_consumer_transactional_emails? &&
        active_integrations.none? { |integration| integration.replaced_customer_emails.include?(template_key) }
    end

    # Returns true if the given URL's origin matches one of the store's allowed origins.
    # See {Spree::AllowedOrigin#matches?} for the matching rules (scheme/host/port).
    #
    # @param url [String] the full URL to check
    # @return [Boolean]
    def allowed_origin?(url)
      return false if url.blank?

      allowed_origins.any? { |allowed_origin| allowed_origin.matches?(url) }
    end

    # The logo emails show: the dedicated mailer logo, else the store logo.
    #
    # @return [ActiveStorage::Attached::One, nil] nil when neither is an image
    def email_logo
      logo = mailer_logo.attached? ? mailer_logo : self.logo
      logo if logo.attached? && logo.variable?
    end

    # The address customers are told to write to: the support address, else the sender address.
    #
    # @return [String, nil]
    def support_email_address
      customer_support_email.presence || mail_from_address
    end

    # Returns the states available for checkout for the store
    # @param country [Spree::Country] the country to get the states for
    # @return [Array<Spree::State>]
    def states_available_for_checkout(country)
      country.states.to_a
    end

    # Returns countries covered by delivery methods. Methods without delivery
    # zones are worldwide, so any such method means every country is covered;
    # otherwise coverage is the union of the attached zones' country, state,
    # and postal-code members.
    #
    # @return [ActiveRecord::Relation<Spree::Country>]
    def countries_with_shipping_coverage
      return Spree::Country.all.sort_by(&:name) if Spree::DeliveryMethod.where(delivery_zone_id: nil).exists?

      zone_ids = Spree::DeliveryMethod.where.not(delivery_zone_id: nil).select(:delivery_zone_id)

      # Every member carries its own country, including state members, so
      # coverage no longer has to resolve a subdivision back to its country.
      country_codes = Spree::DeliveryZoneMember.where(delivery_zone_id: zone_ids).
                      where.not(country_code: nil).distinct.pluck(:country_code)

      country_codes.filter_map { |code| Spree::Country.by_iso(code) }.sort_by(&:name)
    end

    # The operator's own location that accepts returns, or nil when none does.
    #
    # First-party only: `stock_locations` includes every seller's warehouse on a
    # marketplace, and the operator's goods must never be routed into one.
    #
    # Nil rather than a fallback, because the caller's fallback is not ours to
    # guess: {Spree::Returns::Create} answers nil by sending goods back where
    # they shipped from, which is a better destination than a location the
    # merchant told us not to send returns to.
    #
    # @return [Spree::StockLocation, nil]
    def returns_location
      stock_locations.active.first_party.returns_enabled.order_default.first
    end

    # The location the address checklist asks the merchant to fill in: the one
    # that takes returns, falling back to any active location of their own,
    # since the address is also what carriers rate against.
    #
    # Ordered rather than two queries with a fallback — both columns are
    # NOT NULL, so sorting on the flag puts a returns-enabled location first
    # and answers the fallback in the same round trip.
    #
    # Deliberately not `default_stock_location`, which creates the row when it
    # is missing: this is read on every dashboard render (the Getting Started
    # checklist), and a read that writes would provision a location for every
    # store that loaded the page.
    #
    # @return [Spree::StockLocation, nil]
    def primary_location
      stock_locations.active.first_party.order(returns_enabled: :desc, default: :desc, name: :asc).first
    end

    # The store's own default stock location, created if it does not exist yet.
    #
    # Scoped to this store's first-party locations on both counts: unscoped it
    # answered with any store's default, and on a marketplace it would answer
    # with a seller's — putting the operator's stock on someone else's shelf.
    #
    # @return [Spree::StockLocation]
    def default_stock_location
      @default_stock_location ||= begin
        stock_location_scope = stock_locations.first_party.where(default: true)
        stock_location_scope.first || ActiveRecord::Base.connected_to(role: :writing) do
          stock_location_scope.create(default: true, name: I18n.t('spree.default_stock_location_name'),
                                      country_code: default_country&.iso)
        end
      end
    end

    def metric_unit_system?
      preferred_unit_system == 'metric'
    end

    # The zone the store's dates are read in. A saved zone this machine's
    # time zone database does not know (`Asia/Calcutta` on a host without
    # Debian's tzdata-legacy) falls back to the application's zone instead of
    # raising in every job and export that reads it.
    #
    # @return [ActiveSupport::TimeZone]
    def time_zone
      Spree::TimeZones.find(preferred_timezone) || Time.zone
    end

    # A store is where capture settings bottom out, so it resolves to its own
    # preference. Payment methods layer their override on top of this.
    #
    # @return [String] one of Spree::CaptureMethod::CAPTURE_METHODS
    def resolved_capture_method
      preferred_capture_method.presence || Spree::CaptureMethod::DEFAULT_CAPTURE_METHOD
    end

    # @deprecated Use #preferred_capture_method; removed in 6.3.
    def preferred_auto_capture
      Spree::Deprecation.warn('Store#preferred_auto_capture is deprecated and will be removed in Spree 6.3. Use #preferred_capture_method instead.')
      capture_at_checkout?
    end

    # @deprecated Use #preferred_capture_method=; removed in 6.3.
    def preferred_auto_capture=(value)
      Spree::Deprecation.warn('Store#preferred_auto_capture= is deprecated and will be removed in Spree 6.3. Use #preferred_capture_method= instead.')
      # Turning it off only says "not at checkout" — it cannot distinguish
      # dispatch from manual, so an existing on_dispatch choice is preserved.
      self.preferred_capture_method = if value.to_b
                                        'checkout'
                                      elsif capture_at_checkout?
                                        'manual'
                                      else
                                        preferred_capture_method
                                      end
    end

    # @deprecated Use #preferred_capture_method; removed in 6.3.
    def preferred_auto_capture_on_dispatch
      Spree::Deprecation.warn(
        'Store#preferred_auto_capture_on_dispatch is deprecated and will be removed in Spree 6.3. Use #preferred_capture_method instead.'
      )
      capture_on_dispatch?
    end

    # @deprecated Use #preferred_capture_method=; removed in 6.3.
    def preferred_auto_capture_on_dispatch=(value)
      Spree::Deprecation.warn(
        'Store#preferred_auto_capture_on_dispatch= is deprecated and will be removed in Spree 6.3. Use #preferred_capture_method= instead.'
      )
      self.preferred_capture_method = if value.to_b
                                        'on_dispatch'
                                      elsif capture_on_dispatch?
                                        'manual'
                                      else
                                        preferred_capture_method
                                      end
    end

    # The payload is the store in its default language, whichever language
    # the change was written in: a translation saved under `de` still
    # announces the store as storefronts show it by default.
    def event_payload_for(event_name, **params)
      Spree::Current.with_content_locale(default_locale) do
        ::Mobility.with_locale(default_locale) { super }
      end
    end

    # Whether customers fill in any field per item here (an engraving), which
    # is the only way a cart comes to hold several lines of one variant. Not
    # memoized: a store instance can outlive a merchant adding a field, and a
    # request's query cache answers repeats.
    #
    # @return [Boolean]
    def line_item_custom_fields_offered?
      line_item_custom_field_definitions.exists?
    end

    # The fields customers fill in per item, whichever products' types list them.
    #
    # @return [ActiveRecord::Relation<Spree::CustomFieldDefinition>]
    def line_item_custom_field_definitions
      custom_field_definitions.storefront_writable.for_resource_type('Spree::LineItem')
    end

    private

    # A store's events belong to it, whichever store the caller is working in,
    # so they reach this store's webhook endpoints.
    def in_event_store(&block)
      return block.call if Spree::Current.store == self

      Spree::Current.with_store(self, &block)
    end

    def payout_provider_must_be_available
      provider = Spree::ApiTyped.registered_class(Spree.payout_providers, preferred_payout_provider)
      return if provider.nil? || provider.available_for_store?(self)

      errors.add(:preferred_payout_provider, :unavailable,
                 message: I18n.t('spree.errors.messages.payout_provider_unavailable', provider: provider.display_name))
    end

    # Products without a profile fall back to this one, so it must exist
    # from the store's first moment.
    def create_default_delivery_profile
      Spree::Events.disable do
        Spree::DeliveryProfiles::Shipping.create!(store: self, name: 'General', default: true)
      end
    end

    def create_default_policies
      Spree::Events.disable do
        [
          translate_with_store_locale_fallback('spree.terms_of_service'),
          translate_with_store_locale_fallback('spree.privacy_policy'),
          translate_with_store_locale_fallback('spree.returns_policy'),
          translate_with_store_locale_fallback('spree.shipping_policy')
        ].each do |policy_name|
          # Manual exists?/create to work around Mobility bug with find_or_create_by
          next if policies.with_matching_name(policy_name).exists?

          policies.create(name: policy_name)
        end
      end
    end

    # Translates a key using the store's default locale with fallback to :en
    def translate_with_store_locale_fallback(key)
      locale = default_locale.presence&.to_sym || :en
      I18n.t(key, locale: locale, default: I18n.t(key, locale: :en))
    end

    def set_install_id
      self.preferred_install_id = SecureRandom.uuid if preferred_install_id.blank?
    end

    def set_customer_email_confirmation_start
      since = preferred_customer_email_confirmation_required_since.presence || Time.current.iso8601(6)
      self.preferred_customer_email_confirmation_required_since = preferred_require_customer_email_confirmation ? since : nil
    end

    def ensure_default_exists_and_is_unique
      if default
        Spree::Store.where.not(id: id).update_all(default: false)
      elsif Spree::Store.where(default: true).count.zero?
        self.default = true
      end
    end

    def should_generate_new_friendly_id?
      false
    end

    # The very first store keeps the well-known 'default' code (tooling and
    # seeds reference it); every later store derives its code from the name,
    # suffixed until unique — a literal 'default' fallback would collide with
    # the unique index the moment a second store is created. Soft-deleted
    # stores still occupy their code (the unique index has no deleted_at
    # scope), so generation checks with_deleted.
    def set_default_code
      return if code.present?

      self.code =
        if Spree::Store.with_deleted.none?
          'default'
        else
          base = name.to_s.parameterize.presence || 'store'
          candidate = base
          sequence = 2
          while Spree::Store.with_deleted.exists?(code: candidate)
            candidate = "#{base}-#{sequence}"
            sequence += 1
          end
          candidate
        end
    end

    # The storefront URL preference must always hold a canonical origin — it
    # becomes the base for customer-email links and completes the storefront
    # setup task, and the v3 Admin API writes it without any controller-side
    # normalization. Parseable input is canonicalized here; garbage is left
    # in place for the validation below to reject.
    def normalize_preferred_storefront_url
      raw = preferred_storefront_url
      return if raw.blank?

      normalized = Spree::AllowedOrigin.normalize_origin(raw)
      self.preferred_storefront_url = normalized if normalized
    end

    def preferred_storefront_url_is_an_origin
      raw = preferred_storefront_url
      return if raw.blank?
      return if Spree::AllowedOrigin.normalize_origin(raw)

      errors.add(:preferred_storefront_url, :invalid)
    end

    def preferred_admin_locale_is_listed
      locale = preferred_admin_locale
      return if locale.blank? || Spree::Locales::ALL.include?(locale)
      return if awaiting_upgrade?(:admin_locale) { Spree::Locales.listed(locale) }

      errors.add(:preferred_admin_locale, :inclusion)
    end

    def preferred_timezone_is_a_time_zone
      return if Spree::TimeZones.valid?(preferred_timezone)
      return if awaiting_upgrade?(:timezone) { Spree::TimeZones.valid?(Spree::TimeZones.normalize(preferred_timezone)) }

      errors.add(:preferred_timezone, :invalid)
    end

    # A value saved before 6.0 that the store settings upgrade step converts
    # must not block saving the store's other settings until the step runs.
    # The block says whether the step can convert it.
    def awaiting_upgrade?(name)
      return false unless persisted?
      return false unless public_send(:"preferred_#{name}") == (attribute_was('preferences') || {})[name]

      yield.present?
    end

    # The starting value only shapes a counter that does not exist yet — once
    # the first number is issued the counter owns the value, so accepting a
    # change here would persist a setting that can never apply again. The
    # dashboard disables the field; this backs it for API clients.
    def order_number_sequence_start_unchanged_after_first_number
      return unless preferences_changed?

      default = preference_default(:order_number_sequence_start)
      old_value, new_value = changes['preferences'].map do |preferences_hash|
        ((preferences_hash || {})[:order_number_sequence_start] || default).to_i
      end
      return if old_value == new_value
      return unless Spree::NumberSequence.started?(store: self)

      errors.add(:preferred_order_number_sequence_start, :locked_after_first_number)
    end

    def seller_digital_asset_content_types_are_media_types
      bad = Array(preferred_seller_digital_asset_content_types).reject { |type| type.to_s.match?(MEDIA_TYPE_FORMAT) }
      return if bad.empty?

      errors.add(:preferred_seller_digital_asset_content_types, :invalid,
                 message: I18n.t('spree.digital_assets_content_type_list_invalid', types: bad.join(', ')))
    end
  end
end
