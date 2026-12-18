module Spree
  module Orders
    # Draft-order line item update: quantity, metadata, custom fields and the
    # negotiated unit price in one place. Recalculates the order only when money moved —
    # metadata-only edits carry no money impact. Unlike the cart side
    # (Carts::SetQuantity), drafts hold no checkout stock reservations, so
    # there is nothing to re-reserve here.
    #
    # +price+ is tri-state: not passed leaves pricing alone, an amount
    # negotiates the line (stamping +price_source: 'manual'+ so nothing
    # re-prices it), an explicit nil reverts a negotiated line to catalog
    # pricing through the resolver. Overrides are pre-placement only — a
    # placed order's money edits stay fees and discounts.
    class UpdateItem
      prepend Spree::ServiceModule::Base

      # Distinguishes "price not passed" from the explicit +price: nil+ revert.
      PRICE_NOT_PROVIDED = Object.new.freeze

      # @param custom_fields [Array<Hash>, nil] `[{ custom_field_definition_id:, value: }]`, written
      #   with staff rules: any of the line item's fields, `required` advisory. A blank value removes one.
      def call(order:, line_item:, quantity: nil, metadata: nil, price: PRICE_NOT_PROVIDED, custom_fields: nil)
        # Callers load the line before they take the order lock, and a placed
        # line's tax is scaled from the quantity it is changed from, so that
        # has to be the quantity a concurrent edit left, not a stale one.
        line_item.reload
        price_provided = !price.equal?(PRICE_NOT_PROVIDED)

        if price_provided && order.completed?
          return reject_price(line_item, :price_override_not_allowed, I18n.t('spree.cart_line_item.price_override_not_allowed'))
        end

        attributes = {}
        attributes[:quantity] = quantity unless quantity.nil?
        attributes[:metadata] = metadata unless metadata.nil?
        attributes[:custom_fields] = custom_fields unless custom_fields.nil?

        if price_provided && !price.nil?
          manual_price = parse_manual_price(price)
          return reject_price(line_item, :invalid_price, I18n.t('spree.cart_line_item.invalid_price')) if manual_price.nil?

          attributes[:price] = manual_price
          attributes[:price_source] = Spree::LineItem::MANUAL_PRICE_SOURCE
          attributes[:price_list_id] = nil
        end

        quantity_changing = attributes.key?(:quantity) && attributes[:quantity].to_i != line_item.quantity
        reverting = price_provided && price.nil?

        # The revert consults the pricing provider — a network call for an
        # external-pricing store — so it runs before the transaction opens.
        revert_manual_price(order, line_item, attributes) if reverting

        # A savepoint of its own: custom fields are written as they are
        # assigned, so a refused update must take them back with it rather than
        # leave them to the caller's transaction (the API's order lock).
        updated = false
        ActiveRecord::Base.transaction(requires_new: true) do
          raise ActiveRecord::Rollback unless line_item.update(attributes)

          updated = true

          if quantity_changing || price_provided
            Spree::Orders::Recalculate.call(order: order, line_item: line_item)
            order.update_statuses!
          end
        end
        return failure(line_item) unless updated

        success(line_item)
      rescue ActiveRecord::RecordInvalid => e
        # A refused custom field, reported on the line under its place in the request.
        raise unless e.record == line_item

        failure(line_item)
      end

      private

      # failure(record, message) drops the message when the record responds to
      # +errors+; :base rather than :price so Rails does not prefix the
      # attribute name onto it.
      #
      # @param line_item [Spree::LineItem]
      # @param code [Symbol] symbolic rejection carried in +details+
      # @param message [String] human-readable explanation
      # @return [Spree::ServiceModule::Result]
      def reject_price(line_item, code, message)
        line_item.errors.add(:base, code, message: message)
        failure(line_item)
      end

      # finite? is not redundant: BigDecimal parses "NaN" and "Infinity" and
      # neither is negative.
      # @return [BigDecimal, nil]
      def parse_manual_price(value)
        parsed = BigDecimal(value.to_s)
        return if parsed.negative? || !parsed.finite?

        parsed
      rescue ArgumentError
        nil
      end

      # Clears the manual marker in memory, then re-prices through the
      # resolver at the quantity this update lands on. A resolver with no
      # answer (no catalog price in this currency) leaves the amount as it
      # stands — only the marker is guaranteed to clear.
      def revert_manual_price(order, line_item, attributes)
        # Custom fields are written as they are assigned, so they wait for the
        # update inside the savepoint.
        line_item.assign_attributes(
          attributes.except(:custom_fields).merge(price_source: nil, price_list_id: nil)
        )

        result = Spree::Carts::PriceItems.new.call(cart: order, line_items: [line_item])
        Spree::Carts::PriceItems.apply(result.value, persist: false) if result.success?

        # The in-memory assignments (including any resolved price) ride the
        # transactional update below.
        attributes.merge!(
          price: line_item.price,
          price_source: line_item.price_source,
          price_list_id: line_item.price_list_id
        )
      end
    end
  end
end
