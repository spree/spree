module Spree
  module Orders
    # Admin-side order update.
    #
    # Updates Order attributes plus optional line items via a flat `items: [...]`
    # array (matches POST shape and Store API convention). Standalone from
    # Spree::Carts::Update (storefront).
    class Update
      prepend Spree::ServiceModule::Base

      # Market, channel and currency are chosen when the order is created and
      # kept for its life, draft or placed. Its prices, price lists, catalogs,
      # taxes and any payment were all decided in that context, and nothing
      # carries them to another one: an order for another market is a new
      # order. Sending the current value is not a change, so a client echoing
      # the order back is accepted, and the value it sent is dropped rather
      # than written in its own spelling.
      SALES_CONTEXT_ATTRIBUTES = %i[market_id channel_id currency].freeze

      # @param requested_by [Object, nil] who made the edit, recorded on the
      #   order change a placed order's item edits become
      def call(order:, params: {}, requested_by: nil)
        @order = order
        # Each call judges only its own changes, not a refusal left by an
        # earlier call on the same instance.
        @order.errors.clear
        @requested_by = requested_by
        @params = params.to_h.deep_symbolize_keys
        # A blank language keeps the order's own: the save would otherwise fill
        # it from the request's, which the order's market may not offer.
        @params.delete(:locale) if @params.key?(:locale) && @params[:locale].blank?

        items_param = @params.delete(:items)
        address_params = extract_address_params
        scope_store_references

        # requires_new: the rescue below sits outside the block, so joining a
        # caller's open transaction (the API's order lock) would let it commit
        # the half-applied edit.
        ApplicationRecord.transaction(requires_new: true) do
          ship_address_id_before = @order.ship_address_id
          assign_addresses(address_params)

          refuse_sales_context_change
          @order.assign_attributes(@params)
          refuse_unsupported_locale if @order.locale_changed?

          # Raised rather than returned: a `return` from inside the block commits
          # the transaction, leaving the address rows written above behind.
          raise ActiveRecord::RecordInvalid, @order unless @order.save

          # An address row edited in place keeps its id, so an edit to the fields a quote reads counts too.
          # Read before releasing the previous customer's balance: the removal
          # services reload the order, which drops the address's saved changes.
          destination_changed = @order.ship_address_id != ship_address_id_before || @order.ship_address&.saved_change_to_destination?

          release_previous_customer_balance if @order.saved_change_to_customer_id? && !@order.completed?
          process_items(items_param) if items_param

          build_fulfillments(keep_selection: !destination_changed) if items_param || destination_changed

          @order.recalculate_totals!
          @order.update_statuses!
        end

        success(@order.reload)
      rescue ActiveRecord::RecordInvalid => e
        message = e.record.errors.full_messages.to_sentence
        forget_refused_changes
        failure(e.record, message)
      end

      private

      # The transaction rolled the rows back, but the order and the records it
      # holds, such as an address edited in place, still carry the refused
      # values. Reloaded, a retry on this instance starts from what is stored
      # and is taxed and quoted for it. The refusal's errors stay.
      def forget_refused_changes
        refusal = @order.errors.dup
        @order.reload
        @order.errors.copy!(refusal)
      end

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

      def refuse_sales_context_change
        # A Ruby caller can name the market or channel itself rather than its
        # id; judged as the id, it is held to the same rule.
        { market: :market_id, channel: :channel_id }.each do |association, attribute|
          @params[attribute] = @params.delete(association)&.id if @params.key?(association)
        end

        SALES_CONTEXT_ATTRIBUTES.each do |attribute|
          next unless @params.key?(attribute)

          requested = @params.delete(attribute).presence
          requested = requested.to_s.upcase if attribute == :currency && requested
          next if requested == @order.public_send(attribute)

          @order.errors.add(attribute, :cannot_change_after_create)
        end
        raise ActiveRecord::RecordInvalid, @order if @order.errors.any?
      end

      # The language may still change, within the ones the order's market offers.
      def refuse_unsupported_locale
        sales_context = Spree::SalesContext.from_order(@order)
        return if sales_context.valid?

        sales_context.errors.where(:locale).each do |error|
          @order.errors.add(:locale, error.type, message: error.message)
        end
        raise ActiveRecord::RecordInvalid, @order if @order.errors.any?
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
