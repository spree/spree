module Spree
  module Api
    module V3
      class BaseSerializer
        include Alba::Resource
        include Typelizer::DSL

        # Common type hints for fields present in most serializers
        typelize id: :string, created_at: :string, updated_at: :string

        # Use prefixed IDs (Stripe-style) for all API v3 serializers
        # e.g., prod_86Rf07xd4z, variant_k5nR8xLq, or_m3Rp9wXz
        attribute :id do |object|
          next nil unless object.respond_to?(:prefixed_id)

          object.prefixed_id
        end

        # Display strings that are labels, not formatted money.
        FORMATTED_LABELS = %i[display_name display_description display_code display_action].freeze

        # Back-office serializers leave formatting money to the client, which
        # shows it in the admin's own language (docs/plans/6.0-money-correctness.md,
        # PR E): inherited display_* attributes are dropped, and nested prices
        # are written with the admin price serializers, which carry none.
        #
        # @param surface [Symbol] :admin or :seller, whose price serializers to use
        def self.without_formatted_money(surface = :admin)
          without_display_money
          define_method(:price_serializer) { Spree.api.public_send(:"#{surface}_price_serializer") }
          define_method(:price_history_serializer) { Spree.api.public_send(:"#{surface}_price_history_serializer") }
        end

        # Drops the inherited display_* money attributes, keeping labels, and
        # the storefront-only +pricing_access+ code and +price_breaks+, which
        # answer for the shopper asking. Emails use it alone:
        # their templates format amounts with the `money` Liquid filter.
        def self.without_display_money
          _attributes.delete_if { |key, _| display_money?(key) || key.in?(%i[pricing_access price_breaks]) }
        end

        # Declares the +pricing_access+ reason code on a payload that nulls
        # prices — +login_required+ | +company_required+ | a code the
        # registered activation policy supplies — so a storefront renders
        # the right prompt from the code instead of interpreting bare nulls. Null when prices are visible.
        #
        # Store API only: event payloads render these serializers without
        # the request's gating params, and back-office surfaces drop it.
        def self.pricing_access_attribute
          typelize pricing_access: [:string, nullable: true, enum: Spree::Companies::ActivationPolicy::PRICING_ACCESS_CODES,
                                             enum_type_name: 'PricingAccess']
          attribute(:pricing_access, if: proc { params.key?(:pricing_access) }) { |_object| params[:pricing_access] }
        end

        # Declares money attributes, written as decimal strings with exactly
        # the currency's decimal places ("10.00", "1.500", "100"), or up to
        # four for unit prices ("0.0125"). +display_*+ names pass through as
        # formatted. All render +null+ for gated (prices_hidden) guests, keyed
        # off the same +hide_prices+ flag the +price_for+/+price_in+ helpers
        # use, so the whole price surface is gated from one place.
        #
        # @param currency [Symbol, Proc] the record's reader for its currency,
        #   or a block taking the record
        # @param unit_price [Boolean]
        # @param descriptions [Hash{Symbol => String}] what each amount is, for
        #   the API reference and the SDK types
        def self.money_attributes(*names, currency: :currency, unit_price: false, descriptions: {})
          typelize(**names.index_with do |name|
            next display_money_type(name) if display_money?(name)

            descriptions[name] ? [:string, nullable: true, comment: descriptions[name]] : [:string, nullable: true]
          end)

          names.each do |name|
            formatted = display_money?(name)
            attribute(name) do |object|
              next if params[:hide_prices]

              value = object.public_send(name)
              next value if formatted || value.nil?

              code = currency.is_a?(Proc) ? currency.call(object) : object.public_send(currency)
              Spree::Money::Rounding.format(value, code, unit_price: unit_price)
            end
          end
        end

        # A formatted money copy, as opposed to a label such as +display_name+.
        def self.display_money?(name)
          name.to_s.start_with?('display_') && !FORMATTED_LABELS.include?(name.to_sym)
        end

        # The type of a formatted money copy: deprecated in favour of the
        # amount it formats, which clients format in the reader's language.
        def self.display_money_type(name, nullable: true)
          amount = name.to_s.delete_prefix('display_')
          [:string, nullable: nullable,
                    comment: "`#{amount}` formatted with its currency symbol in the request's language.",
                    deprecated: "Format `#{amount}` with its currency instead. Removed in 6.5."]
        end

        # Declares rates and percentages, written as decimal strings without
        # trailing zeros ("0.23", "7.25", "10"). A name ending +_percent+ or
        # +_percentage+ holds 0-100; +rate+ or a name ending +_rate+ holds a
        # fraction.
        def self.rate_attributes(*names)
          typelize(**names.index_with { [:string, nullable: true] })

          names.each do |name|
            attribute(name) { |object| Spree::Money::Rounding.format_decimal(object.public_send(name)) }
          end
        end

        # Declares `<association>_id` attributes carrying the associated
        # record's prefixed id, or nil when there is none. Pass
        # `seller_id: :resolved_seller` when the attribute name and the
        # association it reads differ.
        def self.prefixed_id_attributes(*associations, **renamed)
          associations.index_by { |association| :"#{association}_id" }.merge(renamed).each do |name, association|
            attribute(name) { |object| object.public_send(association)&.prefixed_id }
          end
        end

        # Declares attributes whose column stores a provider or strategy class
        # name, sent as its shorthand (`manual`, `rules`) instead.
        def self.api_type_attributes(*names)
          names.each do |name|
            attribute(name) { |object| Spree::ApiTyped.api_type_for(object.public_send(name)) }
          end
        end

        # Declares a model's settings under their plain names (see
        # `exposes_preferences`) — every exposed one unless named — typed from
        # their declarations so the generated SDK types never drift from the
        # model. Each reads the stored setting, never a reader the model
        # overrides with a fallback.
        #
        #   preference_attributes Spree::Store, except: %i[payout_provider]
        def self.preference_attributes(model, *names, except: [])
          names = model.exposed_preference_names.to_a - except if names.empty?
          definitions = model.preference_definitions
          names.each do |name|
            typelize name => preference_type_hint(Spree::PreferenceSchema::JsonSchema.property_schema(definitions.fetch(name)), name)
            reader = :"preferred_#{name}"
            attribute(name) do |object|
              value = object.public_send(reader)
              value.is_a?(BigDecimal) ? value.to_s('F') : value
            end
          end
        end

        TYPELIZER_TYPES = { 'string' => :string, 'integer' => :number, 'number' => :number, 'boolean' => :boolean }.freeze
        private_constant :TYPELIZER_TYPES

        # The shared name of each setting's value list, so it is defined once
        # in `@spree/core` rather than inline wherever the setting appears.
        PREFERENCE_LIST_NAMES = {
          capture_method: 'CaptureMethod',
          default_payouts_schedule_interval: 'PayoutScheduleInterval',
          document_number_format: 'DocumentNumberFormat',
          email_font: 'EmailFont',
          inventory_provider_failure_policy: 'ProviderFailurePolicy',
          pricing_provider_failure_policy: 'ProviderFailurePolicy',
          seller_option_additions: 'SellerOptionAdditions',
          storefront_access: 'StorefrontAccess',
          unit_system: 'UnitSystem'
        }.freeze
        private_constant :PREFERENCE_LIST_NAMES

        # Settings declared with a code format share the code list request
        # bodies take, so a value read back is the type a write takes.
        FORMAT_CODE_LISTS = { 'iso-country' => :country, 'currency' => :currency, 'locale' => :locale,
                              'timezone' => :time_zone }.freeze
        private_constant :FORMAT_CODE_LISTS

        def self.preference_type_hint(schema, name)
          types = Array(schema['type'])
          options = {}
          options[:nullable] = true if types.include?('null')
          if types.include?('array')
            hint = TYPELIZER_TYPES.fetch(Array(schema.dig('items', 'type')).first, :unknown)
            options[:multi] = true
          else
            hint = TYPELIZER_TYPES.fetch((types - ['null']).first, :unknown)
          end
          if schema['enum']
            options[:enum] = schema['enum'].compact
            options[:enum_type_name] = PREFERENCE_LIST_NAMES[name.to_sym] if PREFERENCE_LIST_NAMES.key?(name.to_sym)
          elsif (code_list = FORMAT_CODE_LISTS[(schema['items'] || schema)['format']])
            options[:enum_type_name], values = Spree::Api::V3::RequestSchema::CODE_LISTS.fetch(code_list)
            options[:enum] = values.call
          end
          options.empty? ? hint : [hint, options]
        end
        private_class_method :preference_type_hint

        # Declares `<slot>_filename`, `<slot>_byte_size` and
        # `<slot>_content_type` for a private attachment, nil when nothing is
        # attached. The file itself is served by the record's download action.
        def self.private_file_attributes(slot)
          { filename: ->(blob) { blob.filename.to_s }, byte_size: :byte_size.to_proc, content_type: :content_type.to_proc }.each do |field, read|
            attribute(:"#{slot}_#{field}") do |record|
              attachment = record.public_send(slot)
              read.call(attachment.blob) if attachment.attached?
            end
          end
          typelize "#{slot}_filename": [:string, nullable: true], "#{slot}_byte_size": ['number | null'],
                   "#{slot}_content_type": [:string, nullable: true]
        end

        # Declares the wire form of an `acted_by` association: the actor's
        # prefixed id, the kind of actor it is, and the expansion. Both
        # halves read off the columns, so naming an actor costs no query and
        # the id and the kind always describe the same row (see
        # docs/plans/6.0-action-actors.md).
        #
        # Declare the matching `typelize` entries alongside, as with any
        # other attribute.
        def self.actor_attributes(*names)
          names.each do |name|
            attribute(:"#{name}_id") { |object| object.acted_by_prefixed_id(name) }

            attribute(:"#{name}_type") do |object|
              Spree::Base.polymorphic_api_type(object.acted_by_type(name))
            end

            # Expanded, it is null when no one acted.
            typelize name => ['Actor', optional: true, nullable: true]
            one name,
                resource: proc { Spree.api.admin_actor_serializer },
                if: proc { expand?(name.to_s) }
          end
        end

        # Declares the opt-in `custom_fields` expand. The Store API sends only
        # values whose definition is storefront visible; Admin API serializers
        # pass `admin: true` to send every value.
        #
        # @param admin [Boolean] whether to send every value rather than only storefront visible ones
        # @param association [Symbol] the storefront values to send, for an audience that sees fewer
        # @return [void]
        def self.expandable_custom_fields(admin: false, association: :storefront_custom_fields)
          if admin
            many :custom_fields,
                 resource: proc { Spree.api.admin_custom_field_serializer },
                 if: proc { expand?('custom_fields') }
          else
            many association,
                 key: :custom_fields,
                 resource: proc { Spree.api.custom_field_serializer },
                 if: proc { expand?('custom_fields') }
          end
        end

        # Plain decimal notation. BigDecimal renders 0.06 as "0.6e-1", which
        # is what a client would otherwise print beside a unit.
        #
        # @param value [BigDecimal, Numeric, nil]
        # @return [String, nil]
        def decimal_string(value)
          return if value.nil?

          BigDecimal(value.to_s).to_s('F')
        end

        # Context accessors
        def current_store
          params[:store]
        end

        def current_currency
          params[:currency]
        end

        def current_user
          params[:user]
        end

        def current_locale
          params[:locale]
        end

        def expands
          @expands ||= Array(params[:expand] || [])
        end

        # Check if an association should be expanded
        # Supports dot notation: expand?('variants') matches both 'variants' and 'variants.media'
        def expand?(name)
          name = name.to_s
          expands.any? { |e| e == name || e.start_with?("#{name}.") }
        end

        # Get nested expands for a given parent
        def nested_expands_for(parent)
          prefix = "#{parent}."
          expands.select { |i| i.start_with?(prefix) }.map { |i| i.sub(prefix, '') }
        end

        # Build nested params for child serializers with depth limit (max 4 levels)
        def nested_params(parent)
          depth = params.fetch(:_expand_depth, 0)
          nested = depth < 4 ? nested_expands_for(parent) : []
          params.merge(expand: nested, _expand_depth: depth + 1)
        end

        private

        # Adds the fields extensions registered for this class
        # (Spree.api.extension_fields), read from the registry on every
        # render as Spree.ransack is, so nothing is copied onto the class. A
        # field never replaces an attribute the serializer writes itself.
        def attributes_to_hash(object, hash)
          super
          Spree.api.extension_fields.for(self.class).each do |field|
            next if @_attributes.key?(field.name)

            set_key_and_attribute_body_from(object, field.name, field.reader, hash)
          end
          hash
        end

        # Override Alba's fetch_attribute to automatically inject nested expand params
        # into child serializers via nested_params.
        # Uses `key` (the public API name, e.g. :categories) for expand lookup,
        # not `attribute.name` (the internal association name, e.g. :taxons).
        def fetch_attribute(obj, key, attribute)
          if attribute.is_a?(Alba::Association)
            nested = nested_params(key)
            yield_if_within(attribute.name.to_sym) { |within| attribute.to_h(obj, params: nested, within: within) }
          else
            super
          end
        end

        # The variant a product leads with in the request's currency: the buy
        # box winner, else the default variant. Resolved in the same currency
        # `price_for` prices in, so the two never describe different rows.
        def featured_variant(product)
          product.featured_variant(currency: current_currency)
        end

        def price_serializer = Spree.api.price_serializer

        def price_history_serializer = Spree.api.price_history_serializer

        # Returns price for a variant using full Price List resolution
        # This may return a price from a price list if applicable
        # Memoized per variant to avoid duplicate queries
        def price_for(variant, quantity: nil)
          return nil unless variant.respond_to?(:price_for)
          return nil if params[:hide_prices]

          @price_for_cache ||= {}
          cache_key = [variant.id, quantity]
          return @price_for_cache[cache_key] if @price_for_cache.key?(cache_key)

          @price_for_cache[cache_key] = variant.price_for(**pricing_options, quantity: quantity)
        end

        # The caller as pricing asks about them.
        def pricing_options
          {
            currency: current_currency,
            store: current_store,
            user: current_user,
            company: params[:company],
            market: params[:market],
            channel: params[:channel],
            country: params[:country]
          }
        end

        # What the caller pays for larger quantities, or nil when they may not
        # see it: price breaks are shown only to a signed-in customer whose
        # company is known, never to a guest or a private customer
        # (docs/plans/6.0-volume-pricing.md).
        #
        # @param variant [Spree::Variant]
        # @return [Array<Spree::PriceBreak>, nil]
        def price_breaks_for(variant)
          return if params[:hide_prices] || !current_user.is_a?(Spree.customer_class)

          company = buying_company
          return if company.nil?

          Spree::PriceBreak.for_context(Spree::Pricing::Context.new(**pricing_options, variant: variant, company: company))
        end

        # The company the caller buys for: the one the request names, else the
        # only one they can buy for.
        def buying_company
          params.key?(:company) ? params[:company] : Spree::Current.standing_company_for(current_user)
        end

        # The buyer's effective purchasing rules for a variant — their
        # catalogs' commercial terms resolved over the variant's own base
        # rules. Read from the request context the same way price_for does,
        # so a storefront gets the stepper matching the price it is quoted.
        #
        # The resolver is request-scoped, not instance-scoped: Alba builds a
        # fresh serializer for every element of a collection, so a memo held
        # here would reload each catalog's override rows once per row on the
        # page. Resolving without the buyer's company would also answer from
        # a different agreement than the one pricing the same page.
        def quantity_rule_for(variant)
          return Spree::QuantityRule.new if current_store.nil?

          Spree::Current.quantity_rules_resolver_for(
            company: buying_company,
            user: current_user,
            channel: params[:channel]
          ).call(variant)
        end

        # Returns the base price for a variant without Price List resolution
        # This is the "original" price before any price list discounts
        # Memoized per variant to avoid duplicate queries
        def price_in(variant)
          return nil unless variant.respond_to?(:price_in)
          return nil if params[:hide_prices]

          @price_in_cache ||= {}
          return @price_in_cache[variant.id] if @price_in_cache.key?(variant.id)

          @price_in_cache[variant.id] = variant.price_in(current_currency)
        end

        # Public URL for an image, or nil without a file. With `variant` (a key of
        # Spree::Config.product_image_variant_sizes) a Spree::Media row is served
        # resized — a video row as its poster. The original file is served
        # otherwise: no variant asked for, an SVG, an attachment without named
        # variants (a category image), or a size the store no longer configures.
        def image_url_for(image, variant: nil)
          return nil if image.nil?

          url_helpers = Rails.application.routes.url_helpers
          if variant && image.is_a?(Spree::Media) && Spree::Config.product_image_variant_sizes.key?(variant)
            still = image.still_image
            return url_helpers.cdn_image_url(still.variant(variant)) if still&.variable?
          end

          return nil unless image.respond_to?(:attached?) && image.attached?

          # Handle Spree::Media rows, which keep the file in `attachment`
          # vs direct ActiveStorage attachments (like taxon.image)
          attachment = image.is_a?(Spree::Media) ? image.attachment : image
          url_helpers.cdn_image_url(attachment)
        end
      end
    end
  end
end
