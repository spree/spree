module Spree
  module Carts
    class Update
      prepend Spree::ServiceModule::Base

      class ShippingAddressOutsideMarket < StandardError; end

      def call(cart:, params:)
        @cart = cart
        @params = params.to_h.deep_symbolize_keys
        was_in_checkout = cart.in_checkout?

        # A transaction of its own, because the API calls this holding the
        # cart's row lock: joined to that one, a refusal below would be
        # rescued here and the address rows it had written would still commit.
        ApplicationRecord.transaction(requires_new: true) do
          select_delivery_rates
          assign_cart_attributes
          resolve_market_from_currency
          clear_shipping_address_if_outside_market
          assign_address(:shipping_address)
          refuse_shipping_address_outside_market
          assign_address(:billing_address)
          assign_default_addresses

          cart.save!
          # Read before the items: processing them reloads the cart, which forgets what this save changed.
          @company_changed = cart.saved_change_to_company_id?
          @destination_changed = destination_changed?
          @new_delivery_destination = new_delivery_destination?

          process_items
          # Before the discount codes, which qualify on the new buyer's prices.
          # Outside try_advance, which would keep the new company beside the
          # previous one's totals when the recalculation fails.
          recalculate_for_company_change if @company_changed
          process_discount_codes
          try_advance
          sync_stock_reservations(was_in_checkout: was_in_checkout)
        end

        success(cart)
      rescue ActiveRecord::RecordNotFound
        raise
      rescue Spree::Pricing::PriceResolution::ProviderUnavailable, Spree::Tax::ProviderError => e
        # A strict store could not confirm a price, or the tax engine did not
        # produce tax. The transaction has rolled back, so the address change is
        # not committed either — better than saving a destination whose prices
        # or tax nobody stood behind.
        #
        # The in-memory cart still holds the rolled-back attributes, though, so
        # a caller that renders the object it passed in would show the customer
        # an address the database never accepted. Reload it to match what was
        # actually kept, carrying the transient warnings across as try_advance
        # does.
        Rails.error.report(e, context: { order_id: cart.id }, source: 'spree.checkout')

        warnings = cart.warnings
        begin
          cart.reload
        rescue StandardError # rubocop:disable Lint/SuppressedException
          # a reload failure must not mask the pricing failure being reported
        end
        cart.warnings |= warnings if warnings.present?

        failure(cart, { code: unavailable_code_for(e), message: unavailable_message_for(e) })
      rescue ShippingAddressOutsideMarket => e
        # The cart in memory still points at the address the rollback refused.
        cart.reload
        failure(cart, { code: 'ship_address_outside_market', message: e.message })
      rescue ActiveRecord::RecordInvalid => e
        # The errors themselves rather than their sentence, so the API can key
        # each one to its field (`custom_fields[0].value`).
        failure(cart, e.record.errors)
      rescue StandardError => e
        failure(cart, e.message)
      end

      MAX_DISCOUNT_CODES = 10

      # Fields assign_cart_attributes handles itself; an extension can't
      # reroute them through a plain assignment.
      CORE_ATTRIBUTES = %i[
        email customer_note po_number market_id currency locale metadata use_shipping
        preferred_stock_location_id company_id po_document_signed_id custom_fields
      ].freeze

      private

      attr_reader :cart, :params

      # Pickup intent counts as a destination change: proposals priced for
      # shipping (or for another counter) are stale once the customer picks
      # or clears a pickup location. A company change also invalidates prices
      # and proposals, even when the shipping destination stays the same.
      def destination_changed?
        cart.saved_change_to_ship_address_id? ||
          cart.saved_change_to_company_id? ||
          cart.saved_change_to_market_id? ||
          cart.saved_change_to_preferred_stock_location_id?
      end

      # Whether the chosen delivery belongs to a place the cart no longer
      # ships to. A market change or a corrected phone number keeps the
      # choice, quoted again.
      def new_delivery_destination?
        cart.saved_change_to_ship_address_id? ||
          cart.saved_change_to_preferred_stock_location_id? ||
          cart.ship_address&.saved_change_to_destination? || false
      end

      # Saved before anything else, because a new address or list of items
      # quotes delivery again and gives every parcel a new id. The new quote
      # keeps a choice saved here, unless the cart now ships somewhere else.
      def select_delivery_rates
        choices = params[:fulfillments]
        return unless choices.is_a?(Array) && choices.any?

        fulfillments = cart.fulfillments.includes(:delivery_rates).index_by(&:prefixed_id)
        chosen_rates = choices.to_h do |choice|
          fulfillment = fulfillments[choice[:id]]
          rate = fulfillment&.delivery_rates&.find { |candidate| candidate.prefixed_id == choice[:selected_delivery_rate_id] }
          refuse_delivery_rate unless rate

          [fulfillment, rate]
        end
        chosen_rates.each { |fulfillment, rate| fulfillment.selected_delivery_rate_id = rate.id unless rate.selected? }
        cart.fulfillments.reset
      end

      def refuse_delivery_rate
        cart.errors.add(:fulfillments, :delivery_rate_unavailable, message: I18n.t('spree.delivery_rate_unavailable'))
        raise ActiveRecord::RecordInvalid, cart
      end

      def assign_cart_attributes
        assign_additional_attributes
        cart.email = params[:email] if params[:email].present?
        cart.customer_note = params[:customer_note] if params.key?(:customer_note)
        cart.po_number = params[:po_number] if params.key?(:po_number)

        assign_market if params[:market_id].present?
        cart.currency = params[:currency].upcase if params[:currency].present?
        cart.locale = params[:locale] if params[:locale].present?
        cart.metadata = cart.metadata.merge(params[:metadata].to_h) if params[:metadata].present?
        cart.use_shipping = params[:use_shipping] if params.key?(:use_shipping)
        assign_preferred_stock_location if params.key?(:preferred_stock_location_id)
        assign_company if params.key?(:company_id)
        assign_po_document if params.key?(:po_document_signed_id)
        cart.storefront_custom_field_values = params[:custom_fields] if params[:custom_fields].present?
      end

      # Columns an extension made writable with
      # `Spree::Cart.additional_permitted_attributes += [...]`.
      def assign_additional_attributes
        keys = Array(Spree::Cart.try(:additional_permitted_attributes)).
               flat_map { |attribute| attribute.is_a?(Hash) ? attribute.keys : attribute }.
               map(&:to_sym) - CORE_ATTRIBUTES
        cart.assign_attributes(params.slice(*keys)) if keys.any?
      end

      # The buyer's purchase order as an ActiveStorage signed blob id — the
      # bytes are normally already in storage by the time this runs. A blank
      # value detaches, so a buyer can withdraw a document they attached in
      # error.
      #
      # An abandoned presigned upload leaves the blob row behind without its
      # bytes, and the buyer's client may still send back the signed id it was
      # handed. ActiveStorage raises a message-less FileNotFoundError for that,
      # which would otherwise reach the storefront as a bare class name.
      def assign_po_document
        value = params[:po_document_signed_id]

        if value.blank?
          cart.po_document.detach
        else
          cart.po_document.attach(value)
        end
      rescue ActiveStorage::FileNotFoundError
        cart.errors.add(:po_document, :po_document_upload_incomplete, message: I18n.t('spree.po_document_upload_incomplete'))
        raise ActiveRecord::RecordInvalid, cart
      end

      # Which company node the purchase is for. Looked up among those the
      # cart's customer has standing over, so someone else's node 404s like one
      # that does not exist, and a guest finds none. The model then validates
      # that the customer may buy for it.
      def assign_company
        value = params[:company_id]

        if value.blank?
          cart.company_id = nil
          return
        end

        policy = Spree.storefront_access_policy_class.new(user: cart.customer, store: cart.store)
        cart.company_id = policy.scope(cart.store.companies).find_by_prefix_id!(value).id
      end

      # Storefront pickup selection: resolves the public prefixed ID (or raw
      # ID) against the store's pickup-enabled locations, intersected with
      # the channel's served set — a counter the channel cannot fulfill from
      # 404s exactly like a non-pickup one. Enforced here at the API boundary,
      # mirroring Orders::Create.
      def assign_preferred_stock_location
        value = params[:preferred_stock_location_id]

        if value.blank?
          cart.preferred_stock_location_id = nil
          return
        end

        eligible = cart.store.stock_locations.pickup_enabled
        eligible = eligible.merge(cart.channel.served_stock_locations) if cart.channel
        cart.preferred_stock_location_id = eligible.find_by_param!(value).id
      end

      def assign_address(address_type)
        address_id_param = params[:"#{address_type}_id"]
        return resolve_and_assign(address_type, address_id_param) if address_id_param.present?

        address_params = params[address_type]
        return unless address_params.is_a?(Hash)

        if address_params[:id].present?
          resolve_and_assign(address_type, address_params[:id])
        else
          with_address_recalc_tracking(address_type) do
            cart.public_send(:"#{address_type}_attributes=", address_params)
          end
        end
      end

      def resolve_and_assign(address_type, prefixed_id)
        address_id = resolve_address_id(prefixed_id)
        assign_address_id(address_type, address_id) if address_id
      end

      def assign_address_id(address_type, address_id)
        return if cart.public_send(:"#{address_type}_id") == address_id

        with_address_recalc_tracking(address_type) do
          cart.public_send(:"#{address_type}_id=", address_id)
        end
      end

      def with_address_recalc_tracking(address_type)
        tax_address_was = cart.tax_address
        yield

        # Shipping changes always affect delivery proposals; billing changes only
        # matter when they shift which address computes tax.
        @address_invalidated = true if address_type == :shipping_address || cart.tax_address != tax_address_was
        @shipping_address_written = true if address_type == :shipping_address
      end

      def process_items
        replace = ActiveModel::Type::Boolean.new.cast(params[:replace_items]) == true
        items = params[:items] if params[:items].is_a?(Array)
        if replace && !items
          cart.errors.add(:items, :blank)
          raise ActiveRecord::RecordInvalid, cart
        end
        return unless items

        # Resolved after the save, so a company named in the same request
        # decides which catalogs the items are checked against. `replace:` is
        # passed only when set, so a custom workflow without it keeps working.
        options = { cart: cart, items: items, orderable_variants: cart.orderable_variants }
        options[:replace] = true if replace
        result = Spree.cart_upsert_items_workflow.call(**options)
        return unless result.failure?

        # Refused custom fields come back keyed to their entry, and stay keyed.
        if result.error.value.is_a?(ActiveModel::Errors)
          cart.errors.merge!(result.error.value)
          raise ActiveRecord::RecordInvalid, cart
        end

        raise StandardError, result.error.to_s
      end

      # The full list of codes: what the cart holds and the list leaves out
      # is taken off, then what the list adds is applied. A refused code is a
      # warning naming it, and the other codes still apply. A cart keeps one
      # code waiting to qualify, so a listed code that ends up not kept is a
      # warning too.
      def process_discount_codes
        return unless params[:discount_codes].is_a?(Array)

        wanted = params[:discount_codes].map { |code| code.to_s.strip.downcase }.compact_blank.uniq
        # Each code is a guess at a promotion, and rate limits count requests.
        if wanted.size > MAX_DISCOUNT_CODES
          cart.errors.add(:discount_codes, :too_many, message: I18n.t('spree.discount_codes_too_many', count: MAX_DISCOUNT_CODES))
          raise ActiveRecord::RecordInvalid, cart
        end
        held = cart.discount_codes
        removed = held - wanted
        added = wanted - held
        return if removed.empty? && added.empty?

        waiting = waiting_discount_code(wanted)
        removed.each { |code| Spree.coupon_handler.new(cart, enable_gift_cards: false).remove(code) }
        warned = added.filter_map { |code| apply_discount_code(code) }

        # Applying a code gives back the one waiting to qualify, so the code
        # to keep waiting (the one already held, else the first new one) is
        # applied again last, whatever its place in the list.
        keep = waiting || warned.find { |w| w[:code] == 'coupon_code_not_eligible' }&.dig(:discount_code)
        if keep && added.last != keep
          warned.reject! { |warning| warning[:discount_code] == keep }
          warned << apply_discount_code(keep)
          warned.compact!
        end

        # The handler writes past this instance; the warnings live only in memory.
        warnings = cart.warnings
        cart.reload
        # A code that lost its place to a later one is told so instead.
        dropped = wanted - cart.discount_codes - warned.filter_map { |w| w[:discount_code] unless w[:code] == 'coupon_code_not_eligible' }
        warned.reject! { |warning| dropped.include?(warning[:discount_code]) }
        not_kept = dropped.map { |code| { code: 'discount_code_not_kept', message: I18n.t('spree.discount_code_not_kept'), discount_code: code } }
        cart.warnings |= warnings + warned + not_kept
      end

      # The listed code the cart holds while it waits to qualify, if any.
      def waiting_discount_code(listed)
        code = cart[:coupon_code].to_s.downcase
        code if listed.include?(code) && cart.promotions.with_coupon_code(code).blank?
      end

      # @return [Hash, nil] the warning for a code that is refused or waits to qualify
      def apply_discount_code(code)
        handler = cart.apply_discount_code(code)
        return if handler.successful?

        { code: handler.status_code.to_s, message: handler.error.presence || I18n.t('spree.coupon_code_not_eligible'), discount_code: code }
      end

      # Legacy `before_transition to: :address` parity: once a signed-in
      # customer is in checkout, blank address slots fill from their saved
      # defaults (assign_default_addresses! guards each slot itself).
      def assign_default_addresses
        return unless cart.customer
        return unless cart.email.present? || cart.ship_address_id.present?

        cart.assign_default_addresses!
      end

      def resolve_address_id(prefixed_id)
        cart.selectable_address(prefixed_id)&.id
      end

      def assign_market
        market = cart.store.markets.find_by_prefix_id!(params[:market_id])
        cart.market = market
        cart.skip_market_resolution = true
      end

      # The cart resolves its market from a new currency when it saves. Doing
      # it now lets the address checks below read the market the save will
      # keep. A currency the cart already has counts too: a cart created with
      # one market's currency and another market's country is moved to the
      # market it is priced in, so naming the currency with an address works.
      def resolve_market_from_currency
        cart.resolve_market_from_currency if params[:currency].present? && !cart.skip_market_resolution
      end

      # When the market changes, clear the shipping address if its country
      # is not part of the new market. The market dictates which countries
      # are available for checkout.
      def clear_shipping_address_if_outside_market
        return unless cart.market_id_changed? && cart.ship_address&.country_code.present?
        return if cart.market_serves_address?(cart.ship_address)

        cart.ship_address = nil
        @address_invalidated = true
      end

      # What a market may buy is decided per market, so an address outside it
      # would deliver a product to a country it is not sold in
      # (docs/plans/6.1-product-market-availability.md). Only an address this
      # request wrote is refused: a cart already holding one is told through
      # its checkout requirements, and can still be edited. An address that
      # failed its own validation is left to the save, which says what is
      # wrong with it.
      def refuse_shipping_address_outside_market
        return unless @shipping_address_written && cart.ship_address&.errors&.none?
        return if cart.market_serves_address?(cart.ship_address)

        raise ShippingAddressOutsideMarket, cart.ship_address_outside_market_message
      end

      # Three ways an external service can leave a sale unpriced, and a
      # customer can only act on what they are told. A refused calculation
      # carries the engine's own words, because "the postcode is not valid for
      # that state" is something they can fix and "please try again" is not.
      # The same split the API's own handler makes: a refusal names something
      # to fix, an outage is worth retrying, and a price that could not be
      # confirmed is neither tax case.
      def unavailable_code_for(error)
        case error
        when Spree::Tax::CalculationRefused then 'tax_calculation_refused'
        when Spree::Tax::ProviderError then 'tax_provider_unavailable'
        else 'provider_unavailable'
        end
      end

      def unavailable_message_for(error)
        case error
        when Spree::Tax::CalculationRefused then error.message.to_s
        when Spree::Tax::ProviderError then I18n.t('spree.cart_line_item.tax_unavailable')
        else I18n.t('spree.cart_line_item.pricing_unavailable')
        end
      end

      # Three-way dispatch on the cart→checkout transition:
      # entering checkout → Reserve, mid-checkout mutation → Extend, reverting to cart → Release.
      # A new destination reserves again, because it can move the units to another origin.
      # A failed Reserve raises so the enclosing transaction rolls back and the
      # outer rescue surfaces the error to the API caller.
      def sync_stock_reservations(was_in_checkout:)
        if !cart.in_checkout?
          Spree::StockReservations::Release.call(cart: cart) if was_in_checkout
        elsif was_in_checkout && !@destination_changed && !@new_delivery_destination
          Spree::StockReservations::Extend.call(cart: cart)
        else
          result = Spree::StockReservations::Reserve.call(cart: cart)
          raise Spree::StockReservations::InsufficientStockError.new(nil, result.error.to_s) if result.failure?
        end
      end

      # Recalculation-on-write: address/market changes re-price, re-tax and
      # rebuild delivery proposals; completion stays explicit via the
      # /carts/:id/complete endpoint (a fully-covered cart must never
      # auto-complete during address updates).
      def try_advance
        return if cart.complete?

        if @company_changed
          # Already recalculated, unless discount codes were processed since.
          cart.recalculate_totals! if params.key?(:discount_codes)
        elsif @address_invalidated || @destination_changed
          cart.recalculate_for_address_change!(keep_selection: !@new_delivery_destination)
        else
          cart.recalculate_totals!
        end
      rescue Spree::Pricing::PriceResolution::ProviderUnavailable, Spree::Tax::ProviderError
        # Deliberately not swallowed like the rest: a strict store refusing to
        # price must roll the whole update back, so `call` sees it and the
        # address change does not commit around unconfirmed prices. A tax engine
        # that cannot answer is the same problem one column over — swallowing it
        # showed the customer a total with tax missing and saved the address
        # anyway, so the mistake only surfaced when they tried to pay.
        raise
      rescue StandardError => e
        Rails.error.report(e, context: { order_id: cart.id }, source: 'spree.checkout')
      ensure
        # A halted transition records warnings on the cart, which reload would drop, so carry them across the reload.
        warnings = cart.warnings
        begin
          cart.reload
        rescue StandardError # rubocop:disable Lint/SuppressedException
          # reload failure must not mask the original result
        end
        cart.warnings |= warnings if warnings.present?
      end

      # Another buyer's prices can change what the cart qualifies for and how
      # much store credit it needs, so the whole cart is recalculated, as after
      # a change to its items.
      def recalculate_for_company_change
        priced = Spree::Carts::PriceItems.new.call(cart: cart, line_items: cart.line_items.reload)
        raise Spree::Pricing::PriceResolution::ProviderUnavailable, priced.error.to_s if priced.failure?

        Spree::Carts::PriceItems.apply(priced.value)
        remove_lines_without_price(priced.value)

        result = Spree.cart_recalculate_workflow.call(
          cart: cart, options: { keep_delivery_selection: !@new_delivery_destination }
        )
        raise StandardError, result.error.to_s if result.failure?
      end

      # A product sold only under the previous company's agreement has no price
      # for this buyer. Kept, the line would sell at the other company's price,
      # so it goes, as it does when the cart moves to a currency it has no price in.
      # When the pricing provider is down nobody knows whether there is a price,
      # so the change is refused rather than the line lost.
      def remove_lines_without_price(resolutions)
        if resolutions.any? { |_line_item, price| price.price.nil? && price.provider_unavailable }
          raise Spree::Pricing::PriceResolution::ProviderUnavailable, I18n.t('spree.cart_line_item.pricing_unavailable')
        end

        priced_lines = resolutions.filter_map { |line_item, price| line_item unless price.price.nil? }
        unpriced_lines = cart.line_items.reject(&:manual_price?) - priced_lines

        unpriced_lines.each do |line_item|
          line_item.destroy!
          cart.warnings |= [{
            code: 'line_item_removed',
            message: I18n.t('spree.cart_line_item.currency_unavailable', li_name: line_item.name, currency: cart.currency),
            line_item_id: line_item.prefixed_id,
            variant_id: line_item.variant.prefixed_id
          }]
        end
      end
    end
  end
end
