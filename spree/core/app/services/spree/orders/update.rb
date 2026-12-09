module Spree
  module Orders
    # Admin-side order update.
    #
    # Updates Order attributes plus optional line items via a flat `items: [...]`
    # array (matches POST shape and Store API convention). Standalone from
    # Spree::Carts::Update (storefront).
    class Update
      prepend Spree::ServiceModule::Base

      # @param requested_by [Object, nil] who made the edit, recorded on the
      #   order change a placed order's item edits become
      def call(order:, params: {}, requested_by: nil)
        @order = order
        @requested_by = requested_by
        @params = params.to_h.deep_symbolize_keys

        items_param = @params.delete(:items)
        address_params = extract_address_params
        scope_store_references

        # requires_new: the rescue below sits outside the block, so joining a
        # caller's open transaction (the API's order lock) would let it commit
        # the half-applied edit.
        ApplicationRecord.transaction(requires_new: true) do
          ship_address_id_before = @order.ship_address_id
          assign_addresses(address_params)

          @order.assign_attributes(@params)
          market_moved = @order.market_id_changed? || @order.currency_changed?
          align_with_market if market_moved || @order.locale_changed?

          # Raised rather than returned: a `return` from inside the block commits
          # the transaction, leaving the address rows written above behind.
          raise ActiveRecord::RecordInvalid, @order unless @order.save

          # An address row edited in place keeps its id, so an edit to the fields a quote reads counts too.
          # Read before releasing the previous customer's balance: the removal
          # services reload the order, which drops the address's saved changes.
          destination_changed = @order.ship_address_id != ship_address_id_before || @order.ship_address&.saved_change_to_destination?

          release_previous_customer_balance if @order.saved_change_to_customer_id? && !@order.completed?
          process_items(items_param) if items_param

          build_fulfillments(keep_selection: !destination_changed) if items_param || destination_changed || market_moved

          @order.recalculate_totals!
          @order.update_statuses!
        end

        success(@order.reload)
      rescue ActiveRecord::RecordInvalid => e
        failure(e.record, e.record.errors.full_messages.to_sentence)
      end

      private

      # The spellings each address accepts, in the order they win. The public
      # name is the documented one; the others are what older callers send.
      ADDRESS_PARAM_ALIASES = {
        ship_address: %i[shipping_address ship_address ship_address_attributes],
        bill_address: %i[billing_address bill_address bill_address_attributes]
      }.freeze

      # Addresses are pulled out of the attribute payload and applied through
      # the deduplicating writers, the way Orders::Create does. Handing a hash
      # to `update` would reach the belongs_to writer and raise instead.
      #
      # Every spelling is removed even when unused: one left behind is either
      # a hash for `update` to choke on, or an `_attributes` key that quietly
      # overwrites the address assigned here.
      def extract_address_params
        ADDRESS_PARAM_ALIASES.transform_values do |aliases|
          aliases.map { |key| @params.delete(key) }.compact.find(&:present?)
        end.compact_blank
      end

      # Named by id in the payload and read through the order's own store, as
      # Orders::Create does: the model only checks that the record exists, so
      # another store's market, channel or warehouse would otherwise be
      # accepted.
      STORE_REFERENCES = {
        market_id: :markets,
        channel_id: :channels,
        preferred_stock_location_id: :stock_locations
      }.freeze

      def scope_store_references
        STORE_REFERENCES.each do |key, association|
          next if @params[key].blank?

          @params[key] = @order.store.public_send(association).find_by_param!(@params[key]).id
        end
      end

      # A market fixes the currency and languages a sale may use, and an
      # update is held to that as Orders::Create is. A draft moved to another
      # market takes that market's currency, and its default language when the
      # current one is not spoken there. A currency or language sent with the move must suit it.
      # A placed order keeps the market and currency it was sold in.
      def align_with_market
        if @order.completed?
          %i[market_id currency].each do |attribute|
            @order.errors.add(attribute, :cannot_change_once_placed) if @order.will_save_change_to_attribute?(attribute)
          end
          raise ActiveRecord::RecordInvalid, @order if @order.errors.any?
        end

        # A market named in the request is kept: only a currency sent without
        # one moves the order to the market selling it. A cleared market falls
        # back to the default one before the move is judged, as the save would.
        @order.resolve_market_from_currency if @order.currency_changed? && @params[:market_id].blank?
        @order.ensure_market_presence

        market = @order.market
        if @order.market_id_changed? && !@order.completed? && market
          @order.currency = market.currency unless @params.key?(:currency)
          @order.locale = market.default_locale unless @params.key?(:locale) || market.supported_locales_list.include?(@order.locale)
        end

        sales_context = Spree::SalesContext.from_order(@order)
        sales_context.errors.each { |error| @order.errors.add(error.attribute, error.type, message: error.message) } unless sales_context.valid?
        refuse_currency_change_with_payments if @order.currency_changed?
        raise ActiveRecord::RecordInvalid, @order if @order.errors.any?

        price_lines_in_market unless @order.completed?
      end

      # Payments, store credit and a gift card were taken in the old currency,
      # and nothing converts them.
      def refuse_currency_change_with_payments
        return unless @order.gift_card.present? || @order.payments.valid.exists?

        @order.errors.add(:currency, :cannot_change_with_payments)
      end

      # Prices the lines as the new market sells them, through the pricing
      # provider, so its price lists and the buyer's catalogs apply. Written
      # before the save, so the save's own base-price re-pricing finds every
      # line already in the new currency and drops none. A negotiated price
      # was agreed in the old currency, so it goes back to catalog pricing,
      # and a line nothing prices in the new currency refuses the move.
      def price_lines_in_market
        currency_changed = @order.currency_changed?
        lines = @order.line_items.to_a
        if currency_changed
          lines.each do |line_item|
            line_item.assign_attributes(currency: @order.currency)
            line_item.assign_attributes(price_source: nil, price_list_id: nil) if line_item.manual_price?
          end
        end

        result = Spree::Carts::PriceItems.call(cart: @order, line_items: lines)
        propagate_step_failure!(result, fallback: 'Failed to price items on order') if result.failure?

        resolutions = result.value.select { |_line_item, price| price.price.present? }
        if currency_changed
          (lines - resolutions.map(&:first)).each do |line_item|
            @order.errors.add(:base, I18n.t('spree.cart_line_item.currency_unavailable', li_name: line_item.name, currency: @order.currency))
          end
          raise ActiveRecord::RecordInvalid, @order if @order.errors.any?
        end

        Spree::Carts::PriceItems.apply(resolutions)
      end

      def assign_addresses(address_params)
        address_params.each do |association, attributes|
          @order.public_send(:"#{association}_attributes=", attributes)
        end
      end

      def process_items(items)
        return change_placed_items(items) if @order.completed?

        result = Spree::Orders::UpsertItems.call(order: @order, items: items)
        propagate_step_failure!(result, fallback: 'Failed to update items on order') if result.failure?
      end

      # A placed order's lines change only through an order change, so the
      # edit is recorded, waits for any open change and runs its hooks, as
      # the order edit screen's does.
      def change_placed_items(items)
        items = Array(items).map { |item| item.to_h.deep_symbolize_keys }
        if items.any? { |item| item.key?(:price) }
          @order.errors.add(:base, I18n.t('spree.cart_line_item.price_override_not_allowed'))
          raise ActiveRecord::RecordInvalid, @order
        end

        actions = items.filter_map { |item| placed_item_action(item) }
        if actions.any?
          result = Spree.order_change_apply_service.call(order: @order, actions: actions, requested_by: @requested_by)
          if result.failure?
            # A refusal such as another open change is a symbol naming its message.
            reason = result.error.respond_to?(:value) ? result.error.value : result.error
            propagate_step_failure!(result, fallback: 'Failed to update items on order') unless reason.is_a?(Symbol)

            @order.errors.add(:base, I18n.t("spree.#{reason}"))
            raise ActiveRecord::RecordInvalid, @order
          end
          # The change wrote through its own copy of the order.
          @order.reload
        end

        merge_line_metadata(items)
      end

      # The item's quantity is where its variant's line ends up: zero or less
      # removes it, and a variant the order does not carry is added.
      def placed_item_action(item)
        quantity = (item[:quantity] || 1).to_i
        line_item = @order.line_items.detect { |line| line.variant_id == variant_key(item) }

        if line_item
          return { kind: 'remove_item', line_item: line_item } unless quantity.positive?
          return if line_item.quantity == quantity

          { kind: 'update_item', line_item: line_item, quantity: quantity }
        elsif quantity.positive?
          { kind: 'add_item', variant: @order.store.variants.find_by_param!(item[:variant_id]), quantity: quantity }
        end
      end

      # Line metadata is the merchant's own note, not part of what was sold,
      # so it is written to the line as an item upsert writes it.
      def merge_line_metadata(items)
        lines = @order.line_items.reload.index_by(&:variant_id)
        items.each do |item|
          next if item[:metadata].blank?

          line_item = lines[variant_key(item)] or next
          line_item.update!(metadata: line_item.metadata.merge(item[:metadata].to_h.stringify_keys))
        end
      end

      # Prefixed or raw, as the item upsert reads it.
      def variant_key(item)
        Spree::Variant.decode_prefixed_id(item[:variant_id]) || item[:variant_id].to_s.to_i
      end

      # Store credit and a named gift card pay only for their owner's orders,
      # so a draft that changes hands gives back what the previous customer
      # put on it. A gift card without a named owner is spendable by anyone
      # holding its code, so it stays.
      def release_previous_customer_balance
        gift_card = @order.gift_card

        if gift_card.nil?
          # Nothing to give back: skip the service, which reloads the order.
          return unless @order.payments.store_credits.valid.exists?

          result = Spree.store_credit_remove_service.call(order: @order)
          propagate_step_failure!(result, fallback: I18n.t('spree.store_credit_paid_by_previous_customer')) if result.failure?
        elsif gift_card.customer_id.present? && gift_card.customer_id != @order.customer_id
          # The remove workflow voids only checkout payments and would detach
          # the card from one already captured, so refuse as store credit does.
          if @order.payments.store_credits.valid.where.not(status: 'checkout').exists?
            @order.errors.add(:base, I18n.t('spree.gift_card_paid_by_previous_customer'))
            raise ActiveRecord::RecordInvalid, @order
          end

          result = Spree.gift_card_remove_workflow.call(order: @order)
          propagate_step_failure!(result, fallback: 'Failed to remove gift card from order') if result.failure?
        end
      end

      def build_fulfillments(keep_selection:)
        result = Spree::Orders::BuildFulfillments.call(order: @order, keep_selection: keep_selection)
        propagate_step_failure!(result, fallback: 'Failed to build shipments') if result.failure?
      end

      # Surface why the step failed on the order, the way Orders::Create does.
      # Raising RecordInvalid with the order's own untouched errors renders a
      # 422 with an empty message, because a rejected batch carries its reason
      # on the Result rather than on the order.
      def propagate_step_failure!(result, fallback:)
        record = result.value
        if record.respond_to?(:errors) && record.errors.any? && record != @order
          record.errors.full_messages.each { |message| @order.errors.add(:base, message) }
        elsif result.error.to_s.present?
          @order.errors.add(:base, result.error.to_s)
        elsif @order.errors.empty?
          @order.errors.add(:base, fallback)
        end

        raise ActiveRecord::RecordInvalid, @order
      end
    end
  end
end
