module Spree
  module Orders
    # Admin-side order creation. One-shot: customer, items, addresses, currency,
    # market, locale, notes, metadata, and a coupon code in a single call.
    # Invalid coupons are non-fatal — the order is created and `result.value`
    # carries `discount_application_errors`.
    #
    # Standalone from Spree::Carts::Create (storefront). Admin-created orders
    # are first-class Spree::Order records (status: 'draft') in 5.x and remain
    # so in 6.0 — Spree::Cart in 6.0 is storefront-only.
    class Create < Spree::Workflow
      attr_reader :discount_application_errors

      # @param store [Spree::Store] the store the order belongs to
      # @param customer [Object, nil] who is ordering, when they are an
      #   existing customer; the order keeps `email` either way
      # @param created_by [Object, nil] who is placing it — a staff member, or
      #   the credential acting for one
      # @param params [Hash] the order's own attributes, plus `items`,
      #   addresses and a coupon code
      # @return [Spree::ServiceModule::Result]
      def perform(store:, customer: nil, created_by: nil, params: {})
        @store = store
        @customer = customer
        @created_by = created_by
        @params = params.to_h.deep_symbolize_keys
        @discount_application_errors = []

        return failure(:store_is_required) if store.nil?

        @sales_context = Spree::SalesContext.new(
          store: store,
          market: (resolve_market if @params[:market_id].present?),
          currency: @params[:currency],
          locale: @params[:locale]
        )
        return refuse_sales_context unless @sales_context.valid?

        position = item_without_quantity
        return refuse_item_quantity(position) if position

        order = nil
        ApplicationRecord.transaction do
          order = build_order
          assign_addresses(order)
          order.tags = @params[:tags] if @params[:tags]
          order.save!

          add_items(order) if @params[:items].present?
          build_fulfillments(order)
          # Promotion rules and calculators read the totals, which adding items leaves stale.
          order.recalculate_totals!
          apply_coupon(order) if @params[:coupon_code].present?
          # Automatic promotions the order qualifies for, as a cart gets them.
          Spree::PromotionHandler::Cart.new(order).activate if order.line_items.any?
          order.recalculate_totals!
        end

        success(order.reload)
      rescue ActiveRecord::RecordInvalid => e
        failure(e.record, e.record.errors.full_messages.to_sentence)
      rescue ActiveStorage::FileNotFoundError
        # An abandoned presigned upload leaves the blob row without its bytes.
        # ActiveStorage raises a message-less error for that, which would
        # otherwise be an unhandled 500 on the Admin API.
        order ||= @store.orders.new
        order.errors.add(:po_document, :po_document_upload_incomplete, message: I18n.t('spree.po_document_upload_incomplete'))
        failure(order, order.errors.full_messages.to_sentence)
      end

      private

      def build_order
        attrs = {
          customer: @customer,
          created_by: @created_by,
          email: @params[:email] || @customer&.email,
          market: @sales_context.market,
          currency: @sales_context.currency,
          locale: @sales_context.locale || Spree::Current.locale,
          customer_note: @params[:customer_note],
          po_number: @params[:po_number],
          internal_note: @params[:internal_note],
          metadata: @params[:metadata].to_h,
          token: Spree::GenerateToken.new.call(Spree::Order),
          status: 'draft'
        }

        # The buyer's purchase order, when it arrived with the paperwork. A
        # signed id, so it assigns like any other attribute.
        attrs[:po_document_signed_id] = @params[:po_document_signed_id] if @params[:po_document_signed_id].present?

        attrs[:channel] = resolve_channel if @params[:channel_id].present?
        attrs[:company] = resolve_company if @params[:company_id].present?
        attrs[:preferred_stock_location] = resolve_preferred_stock_location if @params[:preferred_stock_location_id].present?
        attrs.compact_blank!

        @store.orders.new(attrs)
      end

      def refuse_sales_context
        order = @store.orders.new
        order.errors.merge!(@sales_context.errors)
        failure(order, order.errors.full_messages.to_sentence)
      end

      # Zero removes a line in the upsert vocabulary, but a new order has no
      # line to remove: the item would be dropped without a word. The whole
      # value must be a whole number, or "1abc" would be read as 1.
      #
      # @return [Integer, nil] the position of the first such item, from 1
      def item_without_quantity
        index = Array.wrap(@params[:items]).index do |item|
          quantity = item[:quantity] if item.is_a?(Hash)
          !quantity.nil? && !(quantity.to_s.match?(/\A\d+\z/) && quantity.to_s.to_i >= 1)
        end
        index && (index + 1)
      end

      def refuse_item_quantity(position)
        order = @store.orders.new
        order.errors.add(:base, :item_quantity_must_be_positive,
                         message: I18n.t('spree.order_item_quantity_must_be_positive', position: position))
        failure(order, order.errors.full_messages.to_sentence)
      end

      def resolve_market
        @store.markets.find_by_param!(@params[:market_id])
      end

      def resolve_channel
        @store.channels.find_by_param!(@params[:channel_id])
      end

      def resolve_company
        @store.companies.find_by_param!(@params[:company_id])
      end

      def resolve_preferred_stock_location
        @store.stock_locations.find_by_param!(@params[:preferred_stock_location_id])
      end

      def assign_addresses(order)
        assign_default_addresses(order) if ActiveModel::Type::Boolean.new.cast(@params[:use_customer_default_address])

        assign_address(order, :ship_address, @params[:shipping_address_id], @params[:shipping_address])
        assign_address(order, :bill_address, @params[:billing_address_id], @params[:billing_address])
        order.use_shipping = @params[:use_shipping]
      end

      def assign_default_addresses(order)
        company = order.company

        if company.present?
          order.bill_address = company.default_billing_address&.snapshot
          order.ship_address = company.default_shipping_address&.snapshot
          return
        end

        return if @customer.nil?

        @customer.association(:bill_address).load_target
        @customer.association(:ship_address).load_target
        order.bill_address = @customer.bill_address&.snapshot
        order.ship_address = @customer.ship_address&.snapshot
      end

      def assign_address(order, association, address_id, address_attrs)
        if address_id.present?
          address = order.selectable_address(address_id)
          order.public_send(:"#{association}_id=", address.id) if address
        elsif address_attrs.present?
          order.public_send(:"#{association}_attributes=", address_attrs)
        end
      end

      def add_items(order)
        result = Spree::Orders::UpsertItems.call(
          order: order, items: @params[:items],
          orderable_variants: Spree::SalesContext.from_order(order).orderable_variants
        )
        return if result.success?

        propagate_step_failure!(order, result, fallback: 'Failed to add items to order')
      end

      def build_fulfillments(order)
        result = Spree::Orders::BuildFulfillments.call(order: order)
        return if result.success?

        propagate_step_failure!(order, result, fallback: 'Failed to build shipments')
      end

      # Surface the failing record's errors on the order so the API response
      # carries an actionable message instead of an empty +processing_error+.
      # Falls back to a static message when neither the record nor the result
      # carry one — better than raising +RecordInvalid+ with an empty errors
      # collection.
      def propagate_step_failure!(order, result, fallback:)
        record = result.value
        if record.respond_to?(:errors) && record.errors.any?
          record.errors.full_messages.each { |msg| order.errors.add(:base, msg) }
        elsif result.error.to_s.present?
          order.errors.add(:base, result.error.to_s)
        else
          order.errors.add(:base, fallback)
        end
        raise ActiveRecord::RecordInvalid, order
      end

      def apply_coupon(order)
        order.coupon_code = @params[:coupon_code]
        handler = Spree::PromotionHandler::Coupon.new(order).apply

        if handler.successful?
          order.save!
        else
          @discount_application_errors << {
            code: handler.status_code,
            message: handler.error,
            coupon_code: @params[:coupon_code]
          }
          order.coupon_code = nil
          handler.release_stale_coupon_codes
        end
      end
    end
  end
end
