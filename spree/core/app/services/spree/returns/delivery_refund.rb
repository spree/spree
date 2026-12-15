module Spree
  module Returns
    # What a return may give back for delivery, and what it should.
    #
    # A consumer who withdraws from a distance sale is owed what they paid for
    # delivery (Directive 2011/83/EU, Article 13(1)), except the extra cost of
    # a delivery more expensive than the cheapest standard one offered
    # (Article 13(2)). Rules differ for a partial return, so the suggestion is
    # made only once every unit of the order has been sent back, across all
    # of its returns; staff can always refund more or less, up to what each
    # fulfillment charged and was not given back already.
    class DeliveryRefund
      # @param return_record [Spree::Return]
      def initialize(return_record)
        @return_record = return_record
      end

      # The most this return can give back for delivery: what the order's
      # fulfillments charged, less what its other returns gave back for them.
      #
      # @return [BigDecimal]
      def refundable_total
        fulfillments.sum(0.to_d) { |fulfillment| refundable_for(fulfillment) }
      end

      # What the return should give back for delivery: nothing until the whole
      # order has come back, then for each fulfillment the cheapest standard
      # delivery it offered, never more than the customer paid.
      #
      # @return [BigDecimal]
      def suggested_total
        return 0.to_d unless whole_order_returned?

        fulfillments.sum(0.to_d) do |fulfillment|
          [cheapest_standard_rate(fulfillment), refundable_for(fulfillment)].compact.min
        end
      end

      # Splits a delivery refund across the order's fulfillments, the ones the
      # returned items shipped in first, each up to what it can still give
      # back.
      #
      # @param amount [BigDecimal]
      # @return [Hash{Spree::Fulfillment => BigDecimal}, nil] nil when the
      #   fulfillments cannot give back that much
      def allocate(amount)
        remaining = amount.to_d
        allocation = {}

        fulfillments.each do |fulfillment|
          break unless remaining.positive?

          share = [refundable_for(fulfillment), remaining].min
          next unless share.positive?

          allocation[fulfillment] = share
          remaining -= share
        end

        remaining.positive? ? nil : allocation
      end

      private

      attr_reader :return_record

      delegate :order, to: :return_record

      # The order's fulfillments that charged for delivery, those the returned
      # items shipped in first.
      def fulfillments
        @fulfillments ||= begin
          own_ids = return_record.return_line_items.filter_map { |line| line.fulfillment_item&.fulfillment_id }.uniq
          order.fulfillments.where.not(status: 'canceled').includes(delivery_rates: :delivery_method).
            to_a.select { |fulfillment| fulfillment.final_price.positive? }.
            sort_by { |fulfillment| [own_ids.include?(fulfillment.id) ? 0 : 1, fulfillment.id] }
        end
      end

      def refundable_for(fulfillment)
        [fulfillment.final_price.to_d - given_back_by_other_returns.fetch(fulfillment.id, 0.to_d), 0.to_d].max
      end

      def given_back_by_other_returns
        @given_back_by_other_returns ||= Spree::ReturnDeliveryLine.
                                         joins(:return).
                                         where(fulfillment_id: fulfillments.map(&:id)).
                                         where.not(return_id: return_record.id).
                                         where.not(Spree::Return.table_name => { status: 'canceled' }).
                                         group(:fulfillment_id).
                                         sum(:amount)
      end

      # The price, tax included, of the cheapest priced rate the fulfillment
      # offered that delivers to the customer. Nil when no such rate was kept,
      # and then what the customer paid is suggested.
      def cheapest_standard_rate(fulfillment)
        fulfillment.delivery_rates.
          reject(&:unpriced?).
          select { |rate| standard?(rate.delivery_method) }.
          map { |rate| rate.final_price + (rate.tax_inclusive? ? 0 : rate.additional_tax_total) }.
          min
      end

      def standard?(delivery_method)
        delivery_method.present? && !delivery_method.pickup? && !delivery_method.digital?
      end

      # Every unit sold has been announced or received back across the
      # order's returns that were not canceled.
      def whole_order_returned?
        returned = Spree::ReturnLineItem.
                   joins(:return).
                   where(Spree::Return.table_name => { order_id: order.id }).
                   where.not(Spree::Return.table_name => { status: 'canceled' }).
                   includes(:return).
                   each_with_object(Hash.new(0)) { |line, units| units[line.line_item_id] += line.credited_quantity }

        order.line_items.all? { |line_item| returned[line_item.id] >= line_item.quantity }
      end
    end
  end
end
