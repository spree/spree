module Spree
  module Carts
    class AddItem < Spree::Workflow
      hooks :validate, :after_item_added

      # Hook handlers read these plus the argument readers. Both are nil
      # when the :validate hook runs — it fires before the item is built.
      attr_reader :line_item, :line_item_created

      # @param cart [Spree::Cart, Spree::Order] draft orders ride the same pipeline
      # @param variant [Spree::Variant]
      # @param quantity [Integer, nil] defaults to 1
      # @param metadata [Hash] schemaless developer metadata stored on the line item
      # @param price [BigDecimal, String, nil] negotiated unit price — stamps the
      #   line +price_source: 'manual'+ so repricing leaves it alone. Admin
      #   surface only (draft orders); refused once the order is placed.
      # @param custom_fields [Array<Hash>, nil] the shopper's `[{ key:, value: }]`
      #   for the fields the product's type lists. The add joins a line of the
      #   variant only when that line holds the same values.
      # @param recipient [Hash, nil] who a gift card line is for (email, name,
      #   message, send_at). Refused for any other variant; without one the
      #   cards go to the order's email.
      def perform(variant:, cart: nil, order: nil, quantity: nil, metadata: {}, options: {}, price: nil, custom_fields: nil,
                  recipient: nil)
        if order
          Spree::Deprecation.warn('Calling Spree::Carts::AddItem with order: is deprecated and will be removed in Spree 6.3. Pass cart: instead.')
          cart ||= order
        end
        super(cart: cart, variant: variant, quantity: quantity, metadata: metadata, options: options, price: price,
              custom_fields: custom_fields, recipient: recipient)

        # First, before anything is priced or reserved: a cart whose
        # completion is in flight (or retained behind a payment-covered draft
        # or a divided checkout) must not change under the purchase it
        # supplied. The Store API fences this under its cart lock; a direct
        # call to this workflow has to answer the same way rather than fall
        # through to Reserve and report a misleading stock shortage.
        step :guard_completion_claim

        step :parse_manual_price unless price.nil?
        step :validate_recipient unless recipient.nil?

        # Core behaviour rather than a hook: an agreement's quantity terms are
        # part of what the merchant sold, not an extension's opinion. Before
        # the hook so a host app's own rules see a quantity that already
        # passed the commercial ones.
        step :validate_quantity_rules

        # Veto point — purchase limits, B2B eligibility, per-group rules.
        # Outside the transaction: nothing has been written yet, so a
        # rejection costs no rollback.
        run_hooks :validate

        # Both providers are consulted before the transaction opens: they may
        # be external systems, and a database transaction held open across a
        # network call is how a slow warehouse becomes a table of stuck locks.
        # A negotiated price skips the pricing round: the caller has already
        # answered the question the provider would be asked.
        external_step :check_availability
        external_step :resolve_price if price.nil?

        ApplicationRecord.transaction do
          # Again under the row lock: the external steps above can take a
          # while, and a completion may have claimed the cart since the
          # first check read it.
          step :guard_completion_claim_in_lock
          step :add_to_line_item
          step :handle_stock_reservations if cart.in_checkout?
          step :recalculate, with: -> { Spree.cart_recalculate_workflow }
          run_hooks :after_item_added
        end

        success(line_item)
      end

      private

      # Draft orders (the admin path) carry no completion claim — only a cart
      # does. Read from a fresh copy of the row, not the caller's instance:
      # that one may predate the claim, and may carry in-memory changes the
      # workflow must keep. The error matches the Store API's lock fence so a
      # caller can treat both entry points alike.
      def guard_completion_claim
        return unless guarded_cart?
        return unless completion_holds?(Spree::Cart.find(cart.id))

        reject_claimed_cart
      end

      # Again under the row lock: the external steps can take a while, and a
      # completion may have claimed — or finished — the cart since the first
      # check. A no-op wait on the Store API path, which already holds this
      # lock. +lock.find+ rather than +lock!+, which refuses to discard the
      # caller's in-memory changes (pricing warnings).
      def guard_completion_claim_in_lock
        return unless guarded_cart?
        # Uncached: the query cache could answer the settlement queries with
        # the unlocked read +guard_completion_claim+ made before the lock.
        return unless Spree::Cart.uncached { completion_holds?(Spree::Cart.lock.find(cart.id)) }

        reject_claimed_cart
      end

      def guarded_cart?
        cart.is_a?(Spree::Cart) && cart.persisted?
      end

      # Finalize clears the claim as it stamps +completed_at+, so a finished
      # cart answers false to +completion_claimed?+ and has to be refused on
      # its own.
      def completion_holds?(fresh_cart)
        fresh_cart.completed_at.present? || fresh_cart.completion_claimed?
      end

      def reject_claimed_cart
        failure(cart, code: 'completion_in_progress', message: I18n.t('spree.cart_completion_in_progress'))
      end

      # finite? is not redundant: BigDecimal parses "NaN" and "Infinity" and
      # neither is negative. reject! rather than failure(cart, message), which
      # would drop the message.
      #
      # @return [Spree::ServiceModule::Result, nil] failure when the price is refused
      def parse_manual_price
        if cart.completed?
          errors.add(:base, :price_override_not_allowed, message: I18n.t('spree.cart_line_item.price_override_not_allowed'))
          return failure(cart, errors)
        end

        @manual_price = BigDecimal(price.to_s)
        if @manual_price.negative? || !@manual_price.finite?
          errors.add(:base, :invalid_price, message: I18n.t('spree.cart_line_item.invalid_price'))
          return failure(cart, errors)
        end
      rescue ArgumentError
        errors.add(:base, :invalid_price, message: I18n.t('spree.cart_line_item.invalid_price'))
        failure(cart, errors)
      end

      # Checked before anything is written: a caller holding its own
      # transaction (the API's order lock) would otherwise keep the line a
      # refused recipient was meant for.
      def validate_recipient
        unless variant.gift_card?
          errors.add(:base, :recipient_not_allowed, message: I18n.t('spree.cart_line_item.recipient_not_allowed'))
          failure(cart, errors)
        end

        record = Spree::GiftCardRecipient.new(
          Spree::GiftCardRecipient.permitted(recipient).merge('store' => cart.store, 'line_item' => Spree::LineItem.new(variant: variant))
        )
        failure(record) unless record.valid?
      end

      def save_recipient
        record = @line_item.assign_gift_card_recipient(recipient)
        failure(record) if record.errors.any?
      end

      # Checked against the quantity the cart will END UP holding, not the
      # increment: adding 24 to an existing 24 is an order of 48, which a
      # 48/24 rule allows even though neither 24 does on its own. Every line
      # of the variant counts, whatever the shopper wrote on it.
      def validate_quantity_rules
        message = cart.quantity_rule_violation(variant, resulting_variant_quantity)
        return if message.nil?

        # A symbolic type rather than a bare string, so callers reading
        # `details` get `quantity_rule_violated` rather than the sentence.
        errors.add(:base, :quantity_rule_violated, message: message)
        failure(cart, errors)
      end

      def add_to_line_item
        item_options = options || {}
        requested_quantity = quantity || 1

        # A provider that quoted a real amount is proof the currency is
        # sellable, even when the local catalog holds no price for it — an
        # external system can be the only source for a currency. The internal
        # resolver returns a placeholder with a nil amount when it has none,
        # which is not a quote. A negotiated price is a quote too — the
        # merchant just made it themselves.
        if @manual_price.nil? && resolved_amount.nil? && variant.amount_in(cart.currency).nil?
          failure(variant, "#{variant.name} is not available in #{cart.currency}")
        end

        @line_item = existing_line_item
        @line_item_created = @line_item.nil?

        if @line_item.nil?
          # `LineItem#options=` mass-assigns, so the caller's hash is narrowed
          # to the attributes extensions declare. The variant and quantity are
          # never among them: both were checked and priced above, and an
          # `options` value replacing them would sell something else.
          writable = ::Spree::LineItem.additional_permitted_attributes.flat_map { |a| a.is_a?(Hash) ? a.keys : a }.
                     map(&:to_sym) - [:id, :variant_id, :quantity]

          opts = item_options.symbolize_keys.slice(*writable).
                 merge(currency: cart.currency).
                 delete_if { |_key, value| value.nil? }

          @line_item = cart.line_items.new(quantity: requested_quantity,
                                           variant: variant,
                                           options: opts)
        else
          @line_item.quantity += requested_quantity.to_i
        end

        # Pins inventory placement to a specific fulfillment (admin
        # post-placement adds); :shipment is the legacy option key.
        target = item_options[:fulfillment] || item_options[:shipment]
        @line_item.target_fulfillment = target if target

        @line_item.metadata = metadata.to_h if metadata.present?
        # Checked on the save, on a matched line too, so a key the product
        # does not take is refused rather than ignored.
        @line_item.storefront_custom_field_values = custom_fields if custom_fields.present?

        # Before the save, so the resolved price rides the same write and the
        # quantity-change callback sees the line as already priced.
        apply_resolved_price
        apply_manual_price
        # The recalculation quotes the whole cart. A placed order's does not.
        @line_item.skip_tax_estimation = true if @line_item_created && !cart.completed?
        failure(@line_item) unless @line_item.save

        step :save_recipient if @line_item_created && !recipient.nil?

        @line_item.reload
      end

      # Only external inventory needs asking here — Spree's own stock records
      # are already checked by the line item's availability validator on save,
      # and duplicating that would mean two answers that can disagree.
      def check_availability
        return if cart.store.nil? || cart.store.internal_inventory?

        result = Spree::Carts::CheckAvailability.call(
          cart: cart, items: [{ variant: variant, quantity: resulting_variant_quantity }]
        )
        failure(variant, result.error) if result.failure?

        return if result.value.blank?

        failure(variant, I18n.t('spree.selected_quantity_not_available', item: variant.name.inspect))
      end

      # Asked before the item exists, so the context carries the quantity the
      # line will end up at — a volume price must reflect the whole line, not
      # the increment.
      def resolve_price
        result = Spree::Carts::PriceItems.new.call(cart: cart, line_items: [pricing_probe_line_item])
        failure(variant, result.error) if result.failure?

        @resolved_price = result.value.first
      end

      # The provider is asked about a line item that does not exist yet, so
      # the answer arrives against a stand-in and is transferred onto the real
      # row once it does.
      def pricing_probe_line_item
        Spree::Carts::PriceItems.probe(cart: cart, variant: variant, quantity: resulting_quantity)
      end

      # The amount the pricing step actually resolved, or nil when nothing
      # priced this line.
      def resolved_amount
        @resolved_price&.at(1)&.amount
      end

      def apply_resolved_price
        return if @resolved_price.blank?

        _probe, price = @resolved_price
        Spree::Carts::PriceItems.apply([[@line_item, price]], persist: false)
      end

      # Stamps the negotiated price after any resolved one, so it wins the
      # write, marks the line manual, and detaches it from whatever price list
      # the resolver may have matched.
      def apply_manual_price
        return if @manual_price.nil?

        @line_item.assign_attributes(
          price: @manual_price,
          price_source: Spree::LineItem::MANUAL_PRICE_SOURCE,
          price_list_id: nil
        )
        # The quantity-change callback must not re-ask the provider for a
        # price this save already carries.
        @line_item.price_resolved = true
      end

      # What the line will hold once this add is applied, for its volume price.
      # +to_i+ because quantity arrives off a request as a string.
      def resulting_quantity
        existing_line_item&.quantity.to_i + (quantity.presence || 1).to_i
      end

      # What the cart will hold of the variant once this add is applied, over
      # all its lines: quantity rules and stock count the variant, which
      # customer input can split over several lines.
      def resulting_variant_quantity
        @resulting_variant_quantity ||= cart.variant_quantity(variant.id) + (quantity.presence || 1).to_i
      end

      # The line of the variant holding the same customer input, which this
      # add joins, or nil for a line of its own.
      def existing_line_item
        return @existing_line_item if defined?(@existing_line_item)

        finder_arguments = { cart: cart, variant: variant, options: options || {} }
        finder_arguments[:custom_fields] = custom_fields if custom_fields.present?
        # Only for gift cards, so a host's own finder that predates the
        # keyword keeps working for everything else.
        finder_arguments[:recipient] = recipient if variant.gift_card?
        @existing_line_item = Spree.line_item_by_variant_finder.new.execute(**finder_arguments)
      end

      def handle_stock_reservations
        result = Spree::StockReservations::Reserve.call(cart: cart)
        failure(line_item, result.error) if result.failure?
      end
    end
  end
end
