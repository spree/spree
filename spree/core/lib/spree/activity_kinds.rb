module Spree
  # Which events reach a timeline, and what each one records
  # (docs/plans/6.1-order-timeline.md).
  #
  # A builder turns an event into the attributes of a {Spree::Activity},
  # or into nil when the event says nothing worth showing. It names the
  # `subject` whose timeline the entry goes on — any model that includes
  # {Spree::HasActivities}, such as an order — and may add `order_change` and a
  # small `details` hash;
  # the kind, category and actor are filled in by the subscriber. A builder
  # may answer several entries, each naming its own `kind:` and `category:`.
  #
  #   Spree.activity_kinds.register('loyalty.points_awarded', category: 'loyalty') do |event|
  #     order = Spree::Order.find_by_prefix_id(event.payload['order_id'])
  #     next unless order
  #
  #     { subject: order, details: { points: event.payload['points'] } }
  #   end
  class ActivityKinds
    # What one event records: the category its entries go under and the
    # block that builds them.
    class Kind
      include ActiveModel::Model
      include ActiveModel::Attributes

      attribute :category, :string
      attribute :builder
    end

    POST_SALE_EVENTS = {
      'return' => %w[return.requested return.approved return.received return.refunded return.canceled],
      'exchange' => %w[exchange.requested exchange.approved exchange.received exchange.fulfilled exchange.canceled],
      'claim' => %w[claim.opened claim.approved claim.resolved claim.denied claim.canceled]
    }.freeze

    def initialize
      @kinds = {}
      register_defaults
    end

    # @param event_name [String] the event that records the entry
    # @param category [String] what the timeline groups and filters it under
    # @yieldparam event [Spree::Event]
    # @yieldreturn [Hash, nil] `subject:`, and optionally `order_change:` and `details:`
    def register(event_name, category:, &builder)
      raise ArgumentError, 'A builder block is required' unless builder

      @kinds[event_name.to_s] = Kind.new(category: category.to_s, builder: builder)
    end

    # @param event_name [String]
    def unregister(event_name)
      @kinds.delete(event_name.to_s)
    end

    # @param event_name [String]
    # @return [Kind, nil]
    def [](event_name)
      @kinds[event_name.to_s]
    end

    private

    def register_defaults
      register_customer_kinds
      register_order_kinds
      register_payment_kinds
      register_fulfillment_kinds
      register_order_change_kinds
      register_post_sale_kinds
      register_email_kinds
    end

    # A customer's own timeline: when they were created and erased, and the
    # orders, store credit and gift cards that are theirs. Emails about an
    # order are recorded on the order's.
    def register_customer_kinds
      %w[user.created customer.anonymized].each do |name|
        register(name, category: 'customer') do |event|
          { subject: Spree.customer_class.find_by_prefix_id(event.payload['id']) }
        end
      end

      # A deleted credit was removed by staff before any of it was spent.
      %w[store_credit.created store_credit.deleted].each do |name|
        register(name, category: 'store_credit') do |event|
          credit = Spree::StoreCredit.with_deleted.find_by_prefix_id(event.payload['id'])
          # Spending a gift card draws a store credit for it, which is not credit the customer was given.
          next if credit.nil? || credit.customer.nil? || credit.drawn_from_gift_card?

          { subject: credit.customer,
            details: { store_credit_id: credit.prefixed_id, amount: money(credit.amount, credit.currency), currency: credit.currency } }
        end
      end

      %w[gift_card.created gift_card.canceled].each do |name|
        register(name, category: 'gift_cards') do |event|
          card = Spree::GiftCard.find_by_prefix_id(event.payload['id'])
          next unless card&.customer

          { subject: card.customer,
            details: { gift_card_id: card.prefixed_id, code: card.masked_code, amount: money(card.amount, card.currency), currency: card.currency } }
        end
      end
    end

    def register_order_kinds
      register('order.placed', category: 'order') do |event|
        order = Spree::Order.find_by_prefix_id(event.payload['id'])
        next unless order

        # Checkout settles its payments before the order is placed, when there
        # is no timeline yet, so the placement records them. One settled between
        # placement and this event already has its entry: a capture on dispatch
        # of goods delivered at once.
        recorded = order.activities.where(kind: 'payment.completed').pluck(:details).filter_map { |details| details&.dig('payment_id') }
        unrecorded = order_payments(order).select { |payment, _| payment.completed? && recorded.exclude?(payment.prefixed_id) }
        settled = unrecorded.map do |payment, amount|
          { subject: order, kind: 'payment.completed', details: payment_details(payment, amount) }
        end
        spent = order.payments.valid.store_credits.includes(source: :originator).map { |payment| balance_entry(payment, payment.amount, 'used') }
        [{ subject: order, details: { total: money(order.total, order.currency) } }, *settled, customer_order_entry(order), *spent]
      end

      register('order.approved', category: 'order') { |event| { subject: Spree::Order.find_by_prefix_id(event.payload['id']) } }
      register('order.canceled', category: 'order') do |event|
        order = Spree::Order.find_by_prefix_id(event.payload['id'])
        [{ subject: order }, customer_order_entry(order)] if order
      end
    end

    # The same step on the customer's own timeline, naming the order.
    def customer_order_entry(order)
      return unless order.customer

      { subject: order.customer,
        details: { order_id: order.prefixed_id, number: order.number, total: money(order.total, order.currency), currency: order.currency } }
    end

    # Store credit or a gift card the customer spent on a placed order, or got
    # back from one when the payment was voided or refunded.
    def balance_entry(payment, amount, action)
      credit = payment.source
      order = payment.order
      return unless credit.is_a?(Spree::StoreCredit) && credit.customer && order&.records_activity?

      details = { order_id: order.prefixed_id, number: order.number, amount: money(amount, payment.currency), currency: payment.currency }
      if credit.drawn_from_gift_card?
        card = credit.originator
        { subject: credit.customer, kind: "gift_card.#{action}", category: 'gift_cards',
          details: details.merge(gift_card_id: card.prefixed_id, code: card.masked_code) }
      else
        { subject: credit.customer, kind: "store_credit.#{action}", category: 'store_credit',
          details: details.merge(store_credit_id: credit.prefixed_id) }
      end
    end

    def register_payment_kinds
      # payment.captured accompanies payment.completed for the same
      # settlement, so only the completion is recorded.
      %w[payment.completed payment.capture_failed payment.voided payment.void_failed].each do |name|
        register(name, category: 'payments') do |event|
          payment = Spree::Payment.find_by_prefix_id(event.payload['id'])
          next unless payment

          # A split checkout's payment shows on each order, for that order's share.
          entries = paid_orders(payment).map { |order, amount| { subject: order, details: payment_details(payment, amount) } }
          entries << balance_entry(payment, payment.amount, 'returned') if name == 'payment.voided'
          entries
        end
      end

      # A refund is recorded once the gateway answers: payment.refunded when
      # the money went back (it names the refund in its metadata),
      # refund.requested while the gateway confirms later, refund.failed when
      # it was declined. refund.created fires before the gateway is asked.
      register('payment.refunded', category: 'payments') do |event|
        refund = Spree::Refund.find_by_prefix_id(event.metadata['refund_id'])
        [refund_entry(refund), (balance_entry(refund.payment, refund.amount, 'returned') if refund&.payment)]
      end
      %w[refund.requested refund.failed].each do |name|
        register(name, category: 'payments') { |event| refund_entry(Spree::Refund.find_by_prefix_id(event.payload['id'])) }
      end
    end

    def register_fulfillment_kinds
      %w[fulfillment.fulfilled fulfillment.delivered fulfillment.canceled].each do |name|
        register(name, category: 'fulfillment') do |event|
          fulfillment = Spree::Fulfillment.find_by_prefix_id(event.payload['id'])
          next unless fulfillment&.order

          { subject: fulfillment.order,
            details: { fulfillment_id: fulfillment.prefixed_id, number: fulfillment.number,
                       tracking: fulfillment.tracking, tracking_url: fulfillment.tracking_url }.compact }
        end
      end
    end

    # A change made by a return, exchange or claim is shown under that
    # record's entry. A change requested and confirmed in one call has been
    # confirmed by the time its requested event arrives, so it is recorded
    # once, as confirmed.
    def register_order_change_kinds
      %w[order_change.requested order_change.confirmed order_change.canceled].each do |name|
        register(name, category: 'changes') do |event|
          change = Spree::OrderChange.find_by_prefix_id(event.payload['id'])
          next if change.nil? || change.post_sale_record
          next if name == 'order_change.requested' && !change.requested?
          # A set discarded before it was submitted was never a request.
          next if name == 'order_change.canceled' && change.requested_at.nil?

          { subject: change.order, order_change: change }
        end
      end
    end

    def register_post_sale_kinds
      POST_SALE_EVENTS.each do |prefix, names|
        names.each do |name|
          register(name, category: 'returns') do |event|
            record = "Spree::#{prefix.camelize}".constantize.find_by_prefix_id(event.payload['id'])
            next unless record&.order

            # The restock or replacements the step made, which its event names.
            change = record.order_changes.find_by_prefix_id(event.metadata['order_change_id']) if event.metadata['order_change_id']
            { subject: record.order, order_change: change, details: { "#{prefix}_id": record.prefixed_id, number: record.number } }
          end
        end
      end
    end

    # The emails sent to the customer about an order, once each had left. The
    # entry keeps no address: the dashboard reads it from the order.
    def register_email_kinds
      %w[order.confirmation_sent order.cancellation_sent order.digital_links_sent].each do |name|
        register(name, category: 'emails') do |event|
          { subject: Spree::Order.find_by_prefix_id(event.payload['id']), details: email_details(event) }
        end
      end

      # A split checkout sends one confirmation for the whole purchase.
      register('order_group.confirmation_sent', category: 'emails') do |event|
        group = Spree::OrderGroup.find_by_prefix_id(event.payload['id'])
        next unless group

        group.orders.map { |order| { subject: order, kind: 'order.confirmation_sent', details: email_details(event) } }
      end

      { 'fulfillment' => %w[fulfilled_notification_sent delivered_notification_sent],
        'return' => %w[refund_notification_sent],
        'invoice' => %w[sent] }.each do |prefix, actions|
        actions.each do |action|
          register("#{prefix}.#{action}", category: 'emails') do |event|
            record = "Spree::#{prefix.camelize}".constantize.find_by_prefix_id(event.payload['id'])
            # A seller's commission invoice has no order.
            next unless record&.order

            { subject: record.order, details: email_details(event).merge("#{prefix}_id": record.prefixed_id, number: record.number) }
          end
        end
      end
    end

    def email_details(event)
      event.metadata['resend'] ? { resend: true } : {}
    end

    def refund_entry(refund)
      order = refund&.order || refund&.payment&.order
      return unless order

      # The refund's own reference, never the charge it returns money from.
      details = payment_details(refund.payment).merge(refund_id: refund.prefixed_id, amount: money(refund.amount, order.currency),
                                                      reason: refund.reason&.name, transaction_id: refund.transaction_id.presence)
      { subject: order, details: details.compact }
    end

    # The order's payments, and its share of a split checkout's, each with its amount.
    def order_payments(order)
      own = order.payments.includes(:payment_method, :source).map { |payment| [payment, payment.amount] }
      shares = order.payment_splits.includes(payment: [:payment_method, :source]).map { |split| [split.payment, share(split)] }
      own + shares
    end

    # Who a payment paid, and how much of it each.
    def paid_orders(payment)
      return [[payment.order, payment.amount]] if payment.order

      payment.payment_splits.includes(:order).map { |split| [split.order, share(split)] }
    end

    def share(split)
      split.captured_amount.to_d.positive? ? split.captured_amount : split.authorized_amount
    end

    def payment_details(payment, amount = payment.amount)
      {
        payment_id: payment.prefixed_id,
        payment_method: payment.payment_method&.name,
        amount: money(amount, payment.currency),
        brand: payment.source.try(:brand).presence,
        last4: payment.source.try(:last4).presence,
        transaction_id: payment.response_code.presence
      }.compact
    end

    def money(amount, currency)
      Spree::Money::Rounding.format(amount, currency) unless amount.nil?
    end
  end
end
