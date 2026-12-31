module Spree
  module SampleData
    # Gives a sample seller two months of trade: products of their own, orders
    # that were paid, charged a marketplace fee and shipped, the earnings and
    # payouts those produced, and a few returns and claims to deal with.
    #
    # Every record comes out of the workflow a real one does, so the fee on an
    # order, the seller's earning and the payout always agree. Only the dates
    # are written afterwards, to spread the trade over time.
    class SellerOrders
      prepend Spree::ServiceModule::Base

      PRODUCTS = [
        ['Desk Lamp', 48, 'LAMP'], ['Wall Light', 85, 'WALL'], ['String Lights', 24, 'STRING']
      ].freeze

      FEE_PERCENT = 15

      # Days ago, and the quantity of each product above. Oldest first.
      ORDERS = [
        [54, [1, 0, 1]], [47, [0, 1, 0]], [41, [2, 0, 0]], [33, [0, 0, 3]], [26, [1, 1, 0]],
        [19, [0, 2, 0]], [13, [1, 0, 2]], [8, [0, 1, 1]], [4, [2, 0, 1]], [1, [0, 1, 0]]
      ].freeze

      # The newest orders are still waiting to be shipped.
      UNSHIPPED = 2
      # The oldest orders are settled: paid out, then owed for the next period.
      PAID_OUT = 3
      OWED = 2

      ADDRESS = {
        address1: '1600 Pennsylvania Ave NW', city: 'Washington', state_code: 'DC', postal_code: '20500',
        country_code: 'US', phone: '555-0199'
      }.freeze
      BUYERS = [%w[Grace Hopper], %w[Alan Turing], %w[Katherine Johnson], %w[Edsger Dijkstra]].freeze

      # @param seller [Spree::Seller]
      # @return [Spree::ServiceModule::Result] value is the orders, oldest first
      def call(seller:)
        @seller = seller
        @store = seller.store

        # Checked before anything is created.
        if store.default_market&.country_codes&.exclude?(ADDRESS[:country_code])
          return failure(seller, "sample orders ship to #{ADDRESS[:country_code]}, which the default market does not serve")
        end
        unless store.payout_provider_class <= Spree::PayoutProvider::System
          return failure(seller, 'this store pays sellers through a payment provider, and sample earnings would move real money')
        end

        # All or nothing, so a run that fails can simply be repeated.
        success(ApplicationRecord.transaction { create_trade })
      end

      private

      attr_reader :seller, :store

      def create_trade
        charge_a_fee
        variants = PRODUCTS.map { |name, price, sku| create_variant(name, price, sku) }
        orders = ORDERS.each_with_index.map { |(days_ago, quantities), index| place(variants, quantities, index, days_ago) }

        shipped = orders[0...-UNSHIPPED]
        shipped.first(PAID_OUT).each { |order| ship(order) }
        settle(on: 35.days.ago, reference: "BACS-SAMPLE-#{seller.id}")
        shipped[PAID_OUT, OWED].each { |order| ship(order) }
        settle(on: 20.days.ago)
        # After its sale was settled, so the reversal waits for the next payout.
        refund_a_return(shipped[PAID_OUT + OWED - 1])
        shipped.drop(PAID_OUT + OWED).each { |order| ship(order) }

        open_return(shipped[-1])
        open_claim(shipped[-2])
        orders.map(&:reload)
      end

      # A marketplace that already charges something keeps its own rates.
      def charge_a_fee
        return if store.commission_rates.exists?(enabled: true)

        store.commission_rates.create!(name: 'Sample marketplace fee', kind: 'percentage', value: FEE_PERCENT, enabled: true)
      end

      def create_variant(name, price, sku)
        product = done!(
          Spree.product_create_workflow.call(
            store: store,
            attributes: {
              name: name, seller: seller, status: 'draft',
              variants: [{ sku: "SAMPLE-#{seller.id}-#{sku}", prices: [{ currency: store.default_currency, amount: price.to_s }] }]
            }
          )
        )
        done!(Spree.product_propose_workflow.call(product: product))
        # The marketplace's approval is what puts a seller's product on its channels.
        # A store that reviews no listings has approved it already.
        done!(Spree.product_approve_workflow.call(product: product)) if product.reload.proposed?
        variant = product.reload.default_variant
        variant.stock_levels.find_or_create_by!(stock_location: seller.stock_locations.first!).set_count_on_hand(50)
        variant
      end

      def place(variants, quantities, index, days_ago)
        first_name, last_name = BUYERS[index % BUYERS.size]
        address = ADDRESS.merge(first_name: first_name, last_name: last_name)
        items = variants.zip(quantities).filter_map do |variant, quantity|
          { variant_id: variant.prefixed_id, quantity: quantity } if quantity.positive?
        end
        order = done!(
          Spree.order_create_workflow.call(
            store: store,
            params: {
              email: "#{first_name}.#{last_name}@example.com".downcase, items: items,
              shipping_address: address, billing_address: address
            }
          )
        )
        payment = order.payments.create!(payment_method: payment_method, amount: order.total, status: 'pending')
        done!(Spree.order_complete_workflow.call(order: order, payment_pending: true, notify_customer: false))
        done!(Spree.payment_capture_workflow.call(payment: payment.reload))
        order.reload.update_columns(completed_at: days_ago.days.ago, created_at: days_ago.days.ago)
        done!(Spree.commissions_commission_order_service.call(order: order))
        settle_figures(order)
      end

      def ship(order)
        shipped_at = order.completed_at + 1.day
        order.fulfillments.each do |fulfillment|
          done!(Spree.fulfillment_fulfill_workflow.call(fulfillment: fulfillment, notify_customer: false))
          fulfillment.update_columns(fulfilled_at: shipped_at)
        end
        earning = done!(Spree.seller_transfer_create_workflow.call(order: order.reload))
        earning.update_columns(created_at: shipped_at)
      end

      def settle(on:, reference: nil)
        payout = done!(Spree.seller_payout_sweep_workflow.call(seller: seller, currency: store.default_currency))
        # The seller comes back instead when there is too little for the store's
        # minimum payout.
        return unless payout.is_a?(Spree::SellerPayout)

        payout.update_columns(period_end: on, created_at: on)
        done!(Spree.seller_payout_complete_workflow.call(seller_payout: payout, reference: reference)) if reference
      end

      # Nil when the store's own return policy refuses it, such as its return window.
      def open_return(order)
        result = Spree.return_create_workflow.call(
          order: order, items: [{ fulfillment_item: order.fulfillment_items.first, quantity: 1 }],
          stock_location: seller.stock_locations.first, reason: store.return_reasons.first, memo: 'Sample return'
        )
        # A policy is asked before the return is saved, so a saved one failed later.
        done!(result) if order.returns.exists? || !refused_by_policy?(result)
      end

      # A policy answers with errors on the workflow. Anything else went wrong.
      def refused_by_policy?(result)
        errors = result.error&.value
        errors.is_a?(ActiveModel::Errors) && errors.any? { |error| error.base.is_a?(Spree::Workflow) }
      end

      def refund_a_return(order)
        record = open_return(order)
        return if record.nil?

        done!(Spree.return_approve_workflow.call(return_record: record))
        done!(Spree.return_receive_workflow.call(return_record: record))
        done!(Spree.return_refund_workflow.call(return_record: record))
        order.refunds.each do |refund|
          done!(Spree.seller_transfer_reverse_workflow.call(order: order, amount: refund.amount, refund: refund))
        end
        settle_figures(order)
      end

      # Events are off while sample data loads, and they are what normally
      # brings an order's paid total and statuses up to date.
      def settle_figures(order)
        order.reload.recalculate_totals!
        order.update_statuses!
        order
      end

      def open_claim(order)
        done!(
          Spree.claim_create_workflow.call(
            order: order, items: [{ line_item: order.line_items.first, quantity: 1 }], memo: 'Arrived scratched'
          )
        )
      end

      def payment_method
        @payment_method ||= store.payment_methods.find_or_create_by!(type: 'Spree::PaymentMethod::Check', name: 'Check') do |method|
          method.active = true
          method.storefront_visible = false
        end
      end

      def done!(result)
        raise "Could not create the seller's sample data: #{result.error}" unless result.success?

        result.value
      end
    end
  end
end
