require_relative 'dependencies'
require_relative 'configuration'

module Spree
  module Core
    class Engine < ::Rails::Engine
      Environment = Struct.new(:calculators,
                               :validators,
                               :preferences,
                               :dependencies,
                               :payment_methods,
                               :adjusters,
                               :cart_copiers,
                               :media_viewable_types,
                               :default_tax_provider,
                               :tax_providers,
                               :pricing_providers,
                               :inventory_providers,
                               :default_payout_provider,
                               :payout_providers,
                               :password_validator,
                               :fulfillment_providers,
                               :pickup_point_providers,
                               :tracking_carriers,
                               :stock_splitters,
                               :commission_rules,
                               :delivery_method_rules,
                               :payment_method_rules,
                               :seller_requirements,
                               :delivery_rate_providers,
                               :digital_asset_providers,
                               :delivery_profile_types,
                               :order_routing,
                               :promotions,
                               :pricing,
                               :line_item_comparison_hooks,
                               :data_feed_types,
                               :export_types,
                               :import_types,
                               :taxon_rules,
                               :collection_rules,
                               :time_based_collection_rules,
                               :translatable_resources,
                               :taggable_types,
                               :actor_classes,
                               :custom_fields,
                               :reporting,
                               :admin_agent_tools,
                               :store_agent_tools,
                               :integrations,
                               :maintenance_tasks,
                               :number_generators,
                               :subscribers,
                               :store_authentication_strategies,
                               :admin_authentication_strategies,
                               :seller_authentication_strategies)
      SpreeCalculators = Struct.new(:shipping_methods, :tax_rates, :promotion_actions_create_adjustments, :promotion_actions_create_item_adjustments)
      PromoEnvironment = Struct.new(:rules, :actions)
      PricingEnvironment = Struct.new(:rules)
      OrderRoutingEnvironment = Struct.new(:strategies, :rules)
      CustomFieldsEnvironment = Struct.new(:types, :enabled_resources)
      isolate_namespace Spree
      engine_name 'spree'

      # Register bundled ActionMailer previews so they show up at /rails/mailers
      # without the host app having to copy any files.
      initializer 'spree.mailer_previews' do |app|
        if app.config.action_mailer.show_previews
          app.config.action_mailer.preview_paths << File.expand_path('previews', __dir__)
        end
      end

      initializer 'spree.environment', before: :load_config_initializers do |app|
        # Spree::Validators, not a Struct: the sets carry register/unregister so
        # a host can drop a core rule (see Spree.validators.addresses).
        app.config.spree = Environment.new(SpreeCalculators.new, Spree::Validators.new, Spree::Core::Configuration.new, Spree::Core::Dependencies.new)

        # Registries are seeded before application initializers so extensions
        # and host apps can append their own entries from initializer files.
        # Core's defaults are concatenated in after_initialize below.
        %i[subscribers actor_classes commission_rules delivery_method_rules payment_method_rules seller_requirements
           delivery_rate_providers tax_providers pricing_providers inventory_providers
           payout_providers digital_asset_providers delivery_profile_types pickup_point_providers
           maintenance_tasks cart_copiers].each do |registry|
          app.config.spree[registry] = []
        end
        app.config.spree.line_item_comparison_hooks = Set.new
        app.config.spree.order_routing = OrderRoutingEnvironment.new([], [])
        app.config.spree.custom_fields = CustomFieldsEnvironment.new([], [])
        app.config.spree.promotions = PromoEnvironment.new([])
        app.config.spree.pricing = PricingEnvironment.new([])

        Spree::Config = app.config.spree.preferences
        Spree::Dependencies = app.config.spree.dependencies
        Spree::Deprecation = ActiveSupport::Deprecation.new('6.0', 'Spree')
        app.deprecators[:spree] = Spree::Deprecation
      end

      # Runs after initializers so an explicitly assigned preference — which
      # wins over the environment — is never rejected for a stale env var.
      config.after_initialize do
        Spree::Core::Configuration.validate_env!(Spree::Config)
        Rails.error.subscribe(Spree::RemovedApis::ErrorSubscriber.new)
      end

      # I18n's config lives in fiber/thread-local storage that survives across
      # requests on reused server threads, so a request that never assigns its
      # own locale would render in whatever locale the previous request on the
      # same thread set. The i18n gem ships a middleware that resets it after
      # every request; Rails does not install it by default. Mobility's request
      # state needs no counterpart here — Mobility.locale and Spree's
      # Mobility.store_based_fallbacks live in RequestStore, which is cleared
      # per request by request_store's own middleware.
      initializer 'spree.locale_state_reset' do |app|
        app.middleware.use ::I18n::Middleware
      end

      # Spree's translations cover only part of the English keys in most
      # languages, so the rest fall back to English, the one complete language.
      # `true` (Rails' generated production.rb) falls back to the app's default
      # locale only, so English is added after it. An app that configured its
      # own fallback chain, or turned fallbacks off, keeps its choice.
      initializer 'spree.i18n.fallbacks', before: :load_config_initializers do |app|
        fallbacks = app.config.i18n.fallbacks
        if fallbacks == true
          app.config.i18n.fallbacks = [app.config.i18n.default_locale || :en, :en].uniq
        elsif fallbacks.is_a?(ActiveSupport::OrderedOptions) && fallbacks.empty?
          app.config.i18n.fallbacks = [:en]
        end
      end

      # Spree's gems ship translations for dozens of languages. An app that
      # limits `config.i18n.available_locales` loads only those (and English),
      # instead of parsing every file at boot and discarding the rest.
      initializer 'spree.i18n.locale_files', before: :load_config_initializers do |app|
        allowed = Array(app.config.i18n.available_locales).map(&:to_s)
        next if allowed.empty?

        # A regional file (de-CH) holds only its differences from its base (de).
        locales = allowed | allowed.map { |locale| locale.split('-').first } | ['en']
        %w[Spree::Core::Engine Spree::Api::Engine Spree::Emails::Engine].filter_map(&:safe_constantize).each do |engine|
          engine.config.paths['config/locales'].glob = "{#{locales.join(',')}}.yml"
        end
      end

      # Seeded before application initializers so a host's
      # `config/initializers/spree.rb` can register custom generators.
      initializer 'spree.register.number_generators', before: :load_config_initializers do |app|
        app.config.spree.number_generators = Spree::NumberGenerators::Registry.new
      end

      # The one eligibility rule core ships: a per-market return window,
      # bypassed by staff. Registered before application initializers so a
      # store can unregister it in its own initializer.
      initializer 'spree.returns.register_eligibility_validator', before: :load_config_initializers do
        Spree.hooks.register('returns.create.validate', 'Spree::Returns::EligibilityValidator')
        Spree.hooks.register('exchanges.create.validate', 'Spree::Returns::EligibilityValidator')
      end

      # Seed the reporting vocabulary before app initializers so applications
      # and extensions can register their own metrics/dimensions in
      # config/initializers (see docs/plans/6.0-analytics-semantic-layer.md).
      initializer 'spree.register.reporting', before: :load_config_initializers do |app|
        app.config.spree.reporting = Spree::Reporting::Registry.new
        Spree::Reporting::DefaultVocabulary.install(app.config.spree.reporting)
      end

      # Seed the agent-tool registry before app initializers so applications
      # and extensions can register their own tools and expose their own
      # workflows in config/initializers (see docs/plans/6.0-mcp-server.md).
      # One registry per surface, the way the authentication strategies are
      # split: a storefront agent and a back-office agent share the tool
      # machinery but never the catalog, and a staff tool reaching a customer
      # would be offering the back office to the public.
      initializer 'spree.register.agent_tools', before: :load_config_initializers do |app|
        app.config.spree.admin_agent_tools = Spree::AgentTools::Registry.new(audience: :admin)
        app.config.spree.store_agent_tools = Spree::AgentTools::Registry.new(audience: :store)
        Spree::AgentTools::DefaultCatalog.install(app.config.spree.admin_agent_tools)
      end


      # Country and subdivision names are translated by the countries gem, which
      # only loads the locales it is told about. This runs after initialization
      # because Spree.available_locales reads i18n configuration that is not
      # populated while initializers are still running.
      config.after_initialize do
        ISO3166.configure do |iso_config|
          iso_config.locales = (Spree.configured_locales.map { |locale| locale.to_s.downcase } << 'en').uniq
        end

        Spree::IsoData.reset!
      end

      # Promotion rules need to be evaluated on after initialize otherwise
      # Spree.customer_class would be nil and users might experience errors related
      # to malformed model associations (Spree.customer_class is only defined on
      # the app initializer)
      config.after_initialize do
        Rails.application.config.spree.calculators.shipping_methods = [
          Spree::Calculator::Shipping::FlatPercentItemTotal,
          Spree::Calculator::Shipping::FlatRate,
          Spree::Calculator::Shipping::FlexiRate,
          Spree::Calculator::Shipping::PerItem,
          Spree::Calculator::Shipping::PriceSack,
          Spree::Calculator::Shipping::DigitalDelivery,
        ]

        Rails.application.config.spree.stock_splitters = [
          Spree::Stock::Splitter::DeliveryProfile,
          Spree::Stock::Splitter::Backordered
        ]

        Rails.application.config.spree.payment_methods = [
          Spree::Gateway::Bogus,
          Spree::Gateway::CustomPaymentSourceMethod,
          Spree::PaymentMethod::Check,
          Spree::PaymentMethod::StoreCredit
        ]

        Rails.application.config.spree.adjusters = [
          Spree::Adjusters::Promotion
        ]

        # What a media file can be placed on. The polymorphic viewable column
        # would otherwise accept any constant name, and everything downstream —
        # store resolution, counter caches, the usage panel — reasons about the
        # registered set. An extension placing media on its own model appends
        # to this from an initializer.
        Rails.application.config.spree.media_viewable_types = %w[
          Spree::Product
          Spree::Variant
          Spree::Category
          Spree::Collection
        ]

        # The fallback engine when a market names none (see docs/plans/6.0-tax-provider.md).
        # Assigned only if an initializer file has not already named one — an app
        # that picks its own default must keep it.
        Rails.application.config.spree.default_tax_provider ||= Spree::TaxProvider::Internal

        # Engines a market can select. Concatenated, not assigned: provider gems
        # and host apps append theirs from initializer files, which run first.
        Rails.application.config.spree.tax_providers.concat [Spree::TaxProvider::Internal]
        Rails.application.config.spree.cart_copiers.push(Spree::GiftCardRecipients::CopyFromCart)

        # Pricing and inventory sources. Internal is Spree's own catalog and
        # stock records; connector gems append theirs so a merchant picks from
        # what is installed (see docs/plans/6.0-third-party-pricing-inventory.md).
        Rails.application.config.spree.pricing_providers.concat [Spree::PricingProvider::Internal]
        Rails.application.config.spree.inventory_providers.concat [Spree::InventoryProvider::Internal]
        # 'manual' is the negotiated-price marker on line items, so no pricing
        # engine may answer under it — fail the boot rather than the checkout.
        Spree::PricingProvider.verify_registry!

        # How sellers are paid when a store names nothing: the books are kept
        # and the operator settles offline. Assigned only if an initializer has
        # not already chosen one.
        Rails.application.config.spree.default_payout_provider ||= Spree::PayoutProvider::System
        Rails.application.config.spree.payout_providers.concat [Spree::PayoutProvider::System]

        # Password policy for the default auth models. Swap for corporate rules,
        # breach-list lookups or entropy scoring.
        Rails.application.config.spree.password_validator = Spree::PasswordLengthValidator

        Rails.application.config.spree.fulfillment_providers = [
          Spree::FulfillmentProvider::Manual,
          Spree::FulfillmentProvider::Digital,
          Spree::FulfillmentProvider::Pickup,
          Spree::FulfillmentProvider::PickupPoint
        ]

        # Carriers a merchant can pin a tracking number to, with the public
        # tracking page each one offers (`:tracking` is the placeholder).
        # Hosts and extensions add their own:
        #   Spree.tracking_carriers['my_courier'] = { name: '...', url: '...' }
        # Slugs match the tracking_number gem's courier codes where both know
        # the carrier, so a number auto-detected from its format lands on the
        # same entry a merchant would have picked by hand.
        Rails.application.config.spree.tracking_carriers = {
          'ups' => { name: 'UPS', url: 'https://www.ups.com/track?tracknum=:tracking' },
          'usps' => { name: 'USPS', url: 'https://tools.usps.com/go/TrackConfirmAction?tLabels=:tracking' },
          'fedex' => { name: 'FedEx', url: 'https://www.fedex.com/fedextrack/?trknbr=:tracking' },
          'dhl' => { name: 'DHL Express', url: 'https://www.dhl.com/global-en/home/tracking.html?tracking-id=:tracking' },
          'dpd' => { name: 'DPD', url: 'https://tracking.dpd.de/status/en_US/parcel/:tracking' },
          'gls' => { name: 'GLS', url: 'https://gls-group.eu/EU/en/parcel-tracking?match=:tracking' },
          'inpost' => { name: 'InPost', url: 'https://inpost.pl/sledzenie-przesylek?number=:tracking' },
          'royal_mail' => { name: 'Royal Mail', url: 'https://www.royalmail.com/track-your-item#/tracking-results/:tracking' },
          'evri' => { name: 'Evri', url: 'https://www.evri.com/track/parcel/:tracking' },
          'canada_post' => { name: 'Canada Post', url: 'https://www.canadapost-postescanada.ca/track-reperage/en#/search?searchFor=:tracking' },
          'australia_post' => { name: 'Australia Post', url: 'https://auspost.com.au/mypost/track/#/details/:tracking' },
          'postnl' => { name: 'PostNL', url: 'https://jouw.postnl.nl/track-and-trace/:tracking' },
          'colissimo' => { name: 'Colissimo', url: 'https://www.laposte.fr/outils/suivre-vos-envois?code=:tracking' },
          'chronopost' => { name: 'Chronopost', url: 'https://www.chronopost.fr/tracking-no-cms/suivi-page?listeNumerosLT=:tracking' },
          'poczta_polska' => { name: 'Poczta Polska', url: 'https://emonitoring.poczta-polska.pl/?numer=:tracking' },
          'deutsche_post' => { name: 'Deutsche Post DHL', url: 'https://www.dhl.de/de/privatkunden/pakete-empfangen/verfolgen.html?piececode=:tracking' }
        }

        # Quoting strategies selectable on a delivery method. Internal prices
        # through the method's calculator; carrier gems append theirs.
        Rails.application.config.spree.delivery_rate_providers.concat [
          Spree::DeliveryRateProvider::Internal,
          Spree::DeliveryRateProvider::Freight
        ]

        # Digital asset sources. Core ships the uploaded-file default; host
        # apps append providers that resolve a deliverable elsewhere.
        Rails.application.config.spree.digital_asset_providers.concat [
          Spree::DigitalAssetProvider::File
        ]

        # Profile kinds selectable when creating a delivery profile;
        # extension kinds append theirs.
        Rails.application.config.spree.delivery_profile_types.concat [
          Spree::DeliveryProfiles::Shipping,
          Spree::DeliveryProfiles::Digital
        ]

        # Selectable order routing strategies. The internal Reducer collaborator
        # is intentionally NOT listed — it is not a Strategy::Base. Plugins add
        # their own via this array.
        Rails.application.config.spree.order_routing.strategies.concat [
          Spree::OrderRouting::Strategy::Rules
        ]

        # Available order routing rule kinds. STI dispatches at runtime via the
        # +type+ column; this array is the curated allowlist that drives admin
        # pickers and the rule +type+ validation. Plugins append their own.
        Rails.application.config.spree.order_routing.rules.concat [
          Spree::OrderRouting::Rules::PreferredLocation,
          Spree::OrderRouting::Rules::MinimizeSplits,
          Spree::OrderRouting::Rules::DefaultLocation
        ]

        # Commission targeting rule kinds (docs/plans/6.0-multi-vendor-marketplace.md).
        Rails.application.config.spree.commission_rules.concat [
          Spree::CommissionRules::SellerRule,
          Spree::CommissionRules::CategoryRule,
          Spree::CommissionRules::ProductRule,
          Spree::CommissionRules::ItemTotalRule
        ]

        # Seller onboarding requirement kinds
        # (docs/plans/6.0-seller-onboarding-requirements.md).
        Rails.application.config.spree.seller_requirements.concat [
          Spree::SellerRequirements::AcceptTerms,
          Spree::SellerRequirements::CompleteProfile,
          Spree::SellerRequirements::BillingAddress,
          Spree::SellerRequirements::ReturnsAddress,
          Spree::SellerRequirements::DeliveryMethod,
          Spree::SellerRequirements::PackageType,
          Spree::SellerRequirements::MinimumProducts,
          Spree::SellerRequirements::PayoutAccount,
          Spree::SellerRequirements::RequiredCustomFields,
          Spree::SellerRequirements::Policy,
          Spree::SellerRequirements::Attestation,
          Spree::SellerRequirements::OperatorReview,
          Spree::SellerRequirements::Document
        ]

        # Delivery-method eligibility rule kinds (docs/plans/6.0-delivery-method-rules.md).
        Rails.application.config.spree.delivery_method_rules.concat [
          Spree::DeliveryMethodRules::ItemTotalRule,
          Spree::DeliveryMethodRules::WeightRule,
          Spree::DeliveryMethodRules::ExcludedProductsRule,
          Spree::DeliveryMethodRules::ChannelRule,
          Spree::DeliveryMethodRules::VolumeRule,
          Spree::DeliveryMethodRules::CompanyRule
        ]

        # Payment-method eligibility rule kinds (docs/plans/6.1-payment-method-rules.md).
        Rails.application.config.spree.payment_method_rules.push(
          Spree::PaymentMethodRules::ChannelRule,
          Spree::PaymentMethodRules::MarketRule,
          Spree::PaymentMethodRules::OrderTotalRule,
          Spree::PaymentMethodRules::CustomerGroupRule,
          Spree::PaymentMethodRules::CompanyRule
        )

        Rails.application.config.spree.calculators.promotion_actions_create_adjustments = [
          Spree::Calculator::FlatPercentItemTotal,
          Spree::Calculator::FlatRate,
          Spree::Calculator::FlexiRate,
          Spree::Calculator::TieredPercent,
          Spree::Calculator::TieredFlatRate
        ]

        Rails.application.config.spree.calculators.promotion_actions_create_item_adjustments = [
          Spree::Calculator::PercentOnLineItem,
          Spree::Calculator::FlatRate,
          Spree::Calculator::FlexiRate
        ]

        Rails.application.config.spree.promotions.rules.push(
          Spree::Promotion::Rules::Currency,
          Spree::Promotion::Rules::Country,
          Spree::Promotion::Rules::Channel,
          Spree::Promotion::Rules::Market,
          Spree::Promotion::Rules::ItemTotal,
          Spree::Promotion::Rules::Product,
          Spree::Promotion::Rules::User,
          Spree::Promotion::Rules::CustomerGroup,
          Spree::Promotion::Rules::FirstOrder,
          Spree::Promotion::Rules::UserLoggedIn,
          Spree::Promotion::Rules::OneUsePerUser,
          Spree::Promotion::Rules::Category,
          Spree::Promotion::Rules::Collection,
          Spree::Promotion::Rules::OptionValue
        )

        # Default registry. MarketRule is the only geography rule: price
        # lists that were zone-scoped before 6.0 are converted onto it by
        # `spree:migrate_tax_zones` where the countries match a market, and
        # deactivated with a report where they don't.
        Rails.application.config.spree.pricing.rules.concat [
          Spree::PriceRules::UserRule,
          Spree::PriceRules::CustomerGroupRule,
          Spree::PriceRules::VolumeRule,
          Spree::PriceRules::MarketRule,
          Spree::PriceRules::ChannelRule
        ]

        Rails.application.config.spree.promotions.actions = [
          Promotion::Actions::CreateAdjustment,
          Promotion::Actions::CreateItemAdjustments,
          Promotion::Actions::CreateLineItems,
          Promotion::Actions::FreeShipping
        ]

        Rails.application.config.spree.data_feed_types = [
          Spree::DataFeed::Google
        ]

        Rails.application.config.spree.export_types = [
          Spree::Exports::Products,
          Spree::Exports::ProductTranslations,
          Spree::Exports::Orders,
          Spree::Exports::Customers,
          Spree::Exports::GiftCards,
          Spree::Exports::NewsletterSubscribers,
          Spree::Exports::CouponCodes,
          Spree::Exports::PriceListPrices,
          Spree::Exports::PurchaseOrders,
          Spree::Exports::Report
        ]

        Rails.application.config.spree.import_types = [
          Spree::Imports::Products,
          Spree::Imports::ProductTranslations,
          Spree::Imports::Customers,
          Spree::Imports::PriceListPrices,
          Spree::Imports::PurchaseOrders
        ]

        Rails.application.config.spree.taxon_rules = [
          Spree::TaxonRules::Tag,
          Spree::TaxonRules::AvailableOn,
          Spree::TaxonRules::Sale,
        ]

        # Mirrors config.spree.taxon_rules above. AvailableOn ships with an interim
        # legacy-column implementation; its channel-aware rewrite is a later phase
        # (see docs/plans/6.0-replace-taxons-with-categories.md → Migration Phase 5).
        Rails.application.config.spree.collection_rules = [
          Spree::CollectionRules::Tag,
          Spree::CollectionRules::AvailableOn,
          Spree::CollectionRules::Sale,
          Spree::CollectionRules::Category,
          Spree::CollectionRules::ProductType,
          Spree::CollectionRules::Price,
          Spree::CollectionRules::InStock,
          Spree::CollectionRules::Title,
          Spree::CollectionRules::Seller,
          Spree::CollectionRules::CustomField
        ]

        # Net-new (no taxon_rules equivalent — taxons ship no scheduled refresh).
        # Drives Spree::Collections::RegenerateTimeBasedJob.
        Rails.application.config.spree.time_based_collection_rules = [
          Spree::CollectionRules::AvailableOn,
        ]

        Rails.application.config.spree.translatable_resources = [
          Spree::OptionType,
          Spree::OptionValue,
          Spree::Product,
          Spree::ProductType,
          Spree::Collection,
          Spree::Category,
          Spree::Store,
          Spree::Policy,
          Spree::Seller
        ]

        # Resources that expose tags via `acts_as_taggable_on :tags`. The
        # Admin API's `/tags` autocomplete endpoint accepts these as
        # `taggable_type`, and the SPA `<TagCombobox>` targets them by name.
        # Extend in an app initializer (after :load_config_initializers) to
        # surface custom taggables — e.g.
        #   Rails.application.config.spree.taggable_types << 'MyApp::Seller'.
        Rails.application.config.spree.taggable_types = [
          'Spree::Product',
          'Spree::Order',
          Spree.customer_class.to_s
        ]

        # Models that may be recorded as having performed an action — the
        # vocabulary an `acted_by` association's `*_type` column is validated
        # against. Extend in an app initializer to register an App or bot
        # class, which must include Spree::Actor:
        #   Rails.application.config.spree.actor_classes << 'MyApp::App'.
        #
        # Unioned rather than assigned, so what an initializer registered
        # above survives.
        Rails.application.config.spree.actor_classes |= [
          Spree.admin_user_class.to_s,
          'Spree::ApiKey'
        ]

        Rails.application.config.spree.custom_fields.types = [
          Spree::CustomFields::ShortText,
          Spree::CustomFields::LongText,
          Spree::CustomFields::RichText,
          Spree::CustomFields::Number,
          Spree::CustomFields::Boolean,
          Spree::CustomFields::Json,
          Spree::CustomFields::Date,
          Spree::CustomFields::DateTime,
          Spree::CustomFields::Choice
        ]

        Rails.application.config.spree.custom_fields.enabled_resources = [
          Spree::Address,
          Spree::Brand,
          Spree::Claim,
          Spree::Collection,
          Spree::Company,
          Spree::CreditCard,
          Spree::Exchange,
          Spree::GiftCard,
          Spree::LineItem,
          Spree::Media,
          Spree::NewsletterSubscriber,
          Spree::OptionType,
          Spree::OptionValue,
          Spree::Order,
          Spree::Payment,
          Spree::PaymentMethod,
          Spree::PaymentSource,
          Spree::Product,
          Spree::ProductType,
          Spree::Promotion,
          Spree::PurchaseOrder,
          Spree::Refund,
          Spree::Return,
          Spree::Fulfillment,
          Spree::DeliveryMethod,
          Spree::StockLevel,
          Spree::StockTransfer,
          Spree::Store,
          Spree::StoreCredit,
          Spree::TaxRate,
          Spree::Category,
          Spree::Variant,
          Spree::Seller,
          Spree.customer_class
        ]

        Rails.application.config.spree.integrations = []

        # Upgrade steps backed by a task class are registered from the manifests
        # that name them, so adding a step never means editing a second list.
        Rails.application.config.spree.maintenance_tasks.concat [
          'Spree::MaintenanceTasks::UpgradeStep',
          *Spree::Upgrade.steps.filter_map { |step| step['task_class'] }
        ]

        Rails.application.config.spree.validators.addresses = [
          Spree::Addresses::PhoneValidator
        ]

        # Add core event subscribers
        # Other engines add their subscribers in their own after_initialize blocks
        # Note: Spree::EventLogSubscriber is attached in to_prepare (below) so it
        # survives Zeitwerk code reloads in development.
        Spree.subscribers.push(
          Spree::OrderPlacedSubscriber,
          Spree::OrderCommissionSubscriber,
          Spree::GiftCardIssuanceSubscriber,
          Spree::OrderStatusSubscriber,
          Spree::PaymentSplitSubscriber,
          Spree::SellerTransferSubscriber,
          Spree::SellerTransferReversalSubscriber,
          Spree::ExportSubscriber,
          Spree::ImportEmailSubscriber,
          Spree::InvitationEmailSubscriber,
          Spree::SellerOnboardingSubscriber,
          Spree::AdminUserEmailSubscriber,
          Spree::SellerUserEmailSubscriber,
          Spree::ProductMetricsSubscriber,
          Spree::TaxIdentifierValidationSubscriber
        )

        # Pre-load authentication strategy classes to avoid reflection at request time
        Rails.application.config.spree.store_authentication_strategies = Spree::Authentication::StrategyRegistry.new(
          email: Spree::Authentication::Strategies::EmailPasswordStrategy
        )
        Rails.application.config.spree.admin_authentication_strategies = Spree::Authentication::StrategyRegistry.new(
          email: Spree::Authentication::Strategies::EmailPasswordStrategy
        )
        Rails.application.config.spree.seller_authentication_strategies = Spree::Authentication::StrategyRegistry.new(
          email: Spree::Authentication::Strategies::EmailPasswordStrategy
        )
      end

      # Deprecated constant aliases warn when their file loads. Leaving them
      # out of eager loading keeps every boot quiet; they still load, and
      # warn, the first time something references the old name.
      DEPRECATED_ALIAS_FILES = %w[
        app/models/concerns/spree/user_methods.rb
        app/models/spree/asset.rb
        app/models/spree/classification.rb
        app/models/spree/promotion/rules/taxon.rb
        app/models/spree/promotion_rule_taxon.rb
        app/models/spree/prototype.rb
        app/models/spree/return_authorization_reason.rb
        app/models/spree/shipment.rb
        app/models/spree/shipping_method.rb
        app/models/spree/taxon.rb
        app/services/spree/checkout/add_store_credit.rb
        app/services/spree/checkout/remove_store_credit.rb
      ].freeze

      initializer 'spree.deprecated_aliases.skip_eager_load' do
        Rails.autoloaders.main.do_not_eager_load(*DEPRECATED_ALIAS_FILES.map { |path| root.join(path) })
      end

      # Hands reported errors to the diagnostics error log, resolving the
      # class per call so a development reload picks up the new one.
      module DiagnosticsErrorSubscriber
        def self.report(...) = Spree::Diagnostics::ErrorLog.new.report(...)
      end

      initializer 'spree.diagnostics.error_log' do
        Rails.error.subscribe(DiagnosticsErrorSubscriber)
      end

      # filter sensitive information during logging
      initializer 'spree.params.filter' do |app|
        app.config.filter_parameters += [
          :password,
          :password_confirmation,
          :number,
          :verification_value,
          :client_id,
          :client_secret,
          :refresh_token,
          # The OAuth token exchange posts these. The code is single-use and
          # spent the moment it is logged, but the verifier beside it is what
          # PKCE relies on — logging both hands anyone who can read the log
          # everything they need to race the exchange.
          :code,
          :code_verifier,
          :code_challenge
        ]
      end

      # Records which store owns every uploaded file, and reports attaching a
      # file to another store's record (docs/plans/6.0-uploads-and-file-ownership.md).
      initializer 'spree.active_storage.store_ownership' do
        ActiveSupport.on_load(:active_storage_blob) { include Spree::Uploads::BlobStoreOwnership }
        ActiveSupport.on_load(:active_storage_attachment) { include Spree::Uploads::AttachmentStoreCheck }
      end

      # Apps that followed the Spree tutorial built their own brands: a model,
      # API controllers and serializers under the names Spree now ships.
      # Rails searches the application's directories before an engine's, so a
      # leftover file silently replaces Spree's own. Paths are relative to an
      # autoload root.
      FILES_CHECKED_FOR_SHADOWING = %w[
        spree/brand.rb
        spree/api/v3/brand_serializer.rb
        spree/api/v3/admin/brand_serializer.rb
        spree/api/v3/store/brands_controller.rb
        spree/api/v3/admin/brands_controller.rb
      ].freeze

      initializer 'spree.core.warn_shadowed_files' do |app|
        app.config.after_initialize { Spree::Core::Engine.warn_shadowed_files }
      end

      # Prints one warning to standard error per shadowed file.
      #
      # @return [void]
      def self.warn_shadowed_files
        shadowing_files.each do |spree_file, app_file|
          warn "[Spree WARNING] #{app_file} replaces Spree's own #{spree_file}. Spree 6.1 ships brands; " \
               'delete your copy (see "Brands are part of core" in the Spree 6.1 upgrade guide).'
        end
      end

      # @param dirs [Array<String>] the autoload root directories, in the
      #   order Zeitwerk searches them
      # @param spree_roots [Array<String>] the root directories of Spree's engines
      # @return [Hash{String => String}] Spree files that a file earlier in the
      #   search order replaces, each with that file
      def self.shadowing_files(dirs = Rails.autoloaders.main.dirs, spree_roots = spree_engine_roots)
        FILES_CHECKED_FOR_SHADOWING.each_with_object({}) do |path, found|
          files = dirs.map { |dir| File.join(dir, path) }.select { |file| File.exist?(file) }
          spree_file = files.find { |file| spree_roots.any? { |root| file.start_with?("#{root}/") } }
          next if spree_file.nil? || files.first == spree_file

          found[spree_file] = files.first
        end
      end

      # @return [Array<String>]
      def self.spree_engine_roots
        Rails::Engine.subclasses.select { |engine| engine.name.to_s.start_with?('Spree::') }.map { |engine| engine.root.to_s }
      end

      initializer 'spree.core.checking_migrations' do |app|
        app.config.after_initialize do
          Migrations.new(config, engine_name).check unless Rails.env.test? || Spree::Config.disable_migration_check
        end
      end

      # Activate event subscribers after all engines have registered their subscribers
      # This registers an after_initialize callback late, ensuring it runs after all engine callbacks
      # Needed for console, jobs, and other contexts where to_prepare doesn't run
      initializer 'spree.events.schedule_activation', after: :load_config_initializers do |app|
        app.config.after_initialize do
          Spree::Events.activate!
        end
      end

      # The same contexts, for the concerns extensions add to core models.
      initializer 'spree.model_extensions.schedule_apply', after: :load_config_initializers do |app|
        app.config.after_initialize do
          Spree.model_extensions.apply
        end
      end

      # A hook registered against a key no workflow declares would never fire
      # and never say so. Checking after eager load turns that typo into a
      # boot failure. Skipped when eager loading is off (development,
      # console): workflow classes load lazily there, so a declared hook may
      # simply not be defined yet.
      initializer 'spree.hooks.validate', after: :load_config_initializers do |app|
        app.config.after_initialize do
          Spree.hooks.validate! if app.config.eager_load
        end
      end

      config.to_prepare do
        I18n.load_path.unshift(*(Spree::Core::Engine.config.paths['config/locales'].existent - I18n.load_path))

        ActsAsTaggableOn::Tag.include(Spree::RansackableAttributes)
        ActsAsTaggableOn::Tag.whitelisted_ransackable_attributes = %w[id name]

        # Reloading makes new model classes, which have none of the
        # extensions' concerns yet.
        Spree.model_extensions.apply

        # Reset and re-activate event subscribers on code reload
        # activate! will register all subscribers from Spree.subscribers
        # Note: resolve_subscriber in register_subscribers! handles stale class references
        Spree::Events.reset!
        Spree::Events.activate!

        # Same stale-class problem as the subscribers above, for the provider
        # registries the admin catalogs iterate.
        Spree.refresh_provider_registries!

        # Re-attach event log subscriber if enabled
        if Spree::Config.events_log_enabled
          Spree::EventLogSubscriber.attach_to_notifications
        end
      end
    end
  end
end

require 'spree/core/routes'
