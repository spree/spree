module Spree
  # A customer sends items back and gets their money back.
  #
  # One record owns the whole operation — permission, physical receipt and
  # money back (docs/plans/6.0-returns-exchanges-claims.md), replacing the
  # ReturnAuthorization → CustomerReturn → Reimbursement chain removed in 6.0.
  #
  # The model holds associations, validations and pure reads only. Every
  # transition is a workflow — `Spree::Returns::Receive.call(...)`, never
  # `return.receive!` — so receiving can take the quantities the warehouse
  # actually counted, and refunding can call a payment gateway outside the
  # transaction that writes the status.
  class Return < Spree.base_class
    has_prefix_id :ret

    has_spree_number prefix: 'RET'
    include Spree::ActedBy
    include Spree::NumberIdentifier
    include Spree::SingleStoreResource
    include Spree::HasStatus
    include Spree::HasCustomFields
    include Spree::HasExternalReferences
    include Spree::Metadata
    include Spree::PostSale::Taxation

    publishes_lifecycle_events
    publishes_events :approved, :canceled, :received, :refunded, :requested
    publishes_event :refund_completed
    publishes_event :refund_notification_sent, webhook: false

    has_status :requested, :approved, :received, :refunded, :canceled,
               default: :requested

    belongs_to :order, class_name: 'Spree::Order', inverse_of: :returns
    belongs_to :stock_location, class_name: 'Spree::StockLocation'
    belongs_to :reason, class_name: 'Spree::ReturnReason', optional: true, inverse_of: :returns
    # Staff only. Customer-initiated returns leave this nil — the requester
    # is always order.customer, so no second association is needed.
    acted_by :created_by

    has_many :return_line_items, class_name: 'Spree::ReturnLineItem',
                                 dependent: :destroy, inverse_of: :return
    # The delivery charge it gives back, per fulfillment (Directive 2011/83/EU,
    # Article 13). Written by Spree::Returns::Refund.
    has_many :delivery_lines, -> { order(:id) }, class_name: 'Spree::ReturnDeliveryLine',
                                                 dependent: :destroy, inverse_of: :return
    has_many :refunds, class_name: 'Spree::Refund', as: :originator, dependent: :nullify
    # The change sets that restocked or shipped for it (docs/plans/6.1-order-change-substrate.md).
    has_many :order_changes, class_name: 'Spree::OrderChange', inverse_of: :return, dependent: :nullify
    has_many :store_credits, class_name: 'Spree::StoreCredit', as: :originator, dependent: :nullify
    # The return label and the inbound parcel's journey
    # (docs/plans/6.0-shipping-labels-and-deliveries.md). A delivery reporting
    # arrival never receives the return: arrival is not inspection.
    has_many :shipping_labels, -> { order(:created_at, :id) }, class_name: 'Spree::ShippingLabel', as: :owner, dependent: :destroy
    has_many :deliveries, -> { order(:created_at, :id) }, class_name: 'Spree::Delivery', as: :owner, dependent: :destroy

    validates :return_line_items, presence: true, on: :create

    accepts_nested_attributes_for :return_line_items, allow_destroy: true

    delegate :currency, to: :order

    self.whitelisted_ransackable_attributes = %w[number status created_at]
    search_by :number
    self.whitelisted_ransackable_associations = %w[order reason]

    # The label that currently binds the inbound parcel — bought or uploaded,
    # not refunded. The label workflows refuse a second active one.
    #
    # @return [Spree::ShippingLabel, nil]
    def active_shipping_label
      shipping_labels.active.last
    end

    # The provider that ships this return's label — the one that handled the
    # outbound parcel the returned items travelled in, since that is the
    # carrier account the merchant connected. Manual when nothing shipped
    # through a provider.
    #
    # @return [Spree::FulfillmentProvider::Base]
    def provider
      return_line_items.first&.fulfillment_item&.fulfillment&.provider || Spree::FulfillmentProvider::Manual.new
    end

    # The address the inbound parcel leaves from: where the order shipped to.
    #
    # @return [Spree::Address, nil]
    def ship_from_address
      order.ship_address
    end

    # The returned goods as a package, for providers that need a weight and
    # dimensions to rate a return label. Built at the return's stock
    # location, which is where the parcel is going.
    #
    # @return [Spree::Stock::Package]
    def to_package
      package = Spree::Stock::Package.new(stock_location)
      package.owner = order
      units = returned_units
      units.group_by(&:status).each { |status, items| package.add_multiple(items, status.to_sym) }
      package
    end

    # The units as the parcel coming back holds them: a partial return sends
    # back what the customer is returning, not everything that shipped. The
    # copies are never saved — the shipment's own record of what left is not
    # ours to rewrite, and it is what a second return is measured against.
    #
    # @return [Array<Spree::FulfillmentItem>]
    def returned_units
      return_line_items.includes(:fulfillment_item).filter_map do |return_line_item|
        unit = return_line_item.fulfillment_item
        next if unit.nil?

        quantity = return_line_item.quantity.to_i
        next unit if quantity <= 0 || quantity == unit.quantity.to_i

        # `dup` rather than a new record: the packer reads variant, line item
        # and status off the unit, and a copy carries all of it.
        unit.dup.tap { |returned| returned.quantity = quantity }
      end
    end

    # Whether the warehouse has reported on this return.
    #
    # @return [Boolean]
    def counted?
      received? || refunded?
    end

    # What the customer is owed for the items being returned and the delivery
    # given back with them, tax included.
    def refund_total
      return_line_items.sum(&:refund_amount) + delivery_refund_total
    end

    # The tax inside {#refund_total}.
    def refund_tax_total
      return_line_items.sum(&:refund_tax_amount) + delivery_lines.sum(0.to_d, &:refund_tax_amount)
    end

    # The delivery charge inside {#refund_total}, tax included.
    #
    # @return [BigDecimal]
    def delivery_refund_total
      delivery_lines.sum(0.to_d, &:amount)
    end

    # The most this return can give back for delivery, across every
    # fulfillment of the order and net of what its other returns gave back.
    #
    # @return [BigDecimal]
    def delivery_refundable_total
      Spree::Returns::DeliveryRefund.new(self).refundable_total
    end

    # What this return should give back for delivery: once the whole order
    # has come back, the cheapest standard delivery each fulfillment offered,
    # never more than the customer paid for it. Zero for a partial return.
    #
    # @return [BigDecimal]
    def suggested_delivery_refund
      Spree::Returns::DeliveryRefund.new(self).suggested_total
    end

    # The lines a refund pays out on: the returned items, then the delivery.
    #
    # @return [Array<Spree::ReturnLineItem, Spree::ReturnDeliveryLine>]
    def refund_lines
      return_line_items.to_a + delivery_lines.to_a
    end

    # What a refund from this return paid for, line by line. Only ever what
    # the warehouse counted: the seller's clawback is built from this, and a
    # line nobody counted earned nothing back.
    #
    # @return [Hash{Integer => BigDecimal}] line item id => amount
    def refunded_line_amounts
      return {} unless counted?

      return_line_items.each_with_object(Hash.new(0)) do |line, amounts|
        amount = line.refund_amount
        next if amount.zero?

        amounts[line.line_item_id] += amount
      end
    end

    # The tax inside {#refunded_line_amounts}, for the lines whose tax is
    # recorded.
    #
    # @return [Hash{Integer => BigDecimal}] line item id => tax
    def refunded_line_taxes
      return {} unless counted?

      return_line_items.each_with_object(Hash.new(0)) do |line, taxes|
        next if line.refund_amount.zero? || !line.settles_tax?

        taxes[line.line_item_id] += line.refund_tax_amount
      end
    end

    # The delivery a refund from this return paid for, beside
    # {#refunded_line_amounts}.
    #
    # @return [BigDecimal]
    def refunded_delivery_amount
      counted? ? delivery_refund_total : 0.to_d
    end

    # What has actually been refunded so far — a return can be refunded in
    # more than one step (part to store credit, part to the card), and store
    # credit is its own ledger rather than a Spree::Refund row.
    # A failed refund gave nothing back; one still requested holds its amount.
    def refunded_total
      refunds_given = if read_association_in_memory?(:refunds)
                        refunds.reject(&:failed?).sum(0.to_d, &:amount)
                      else
                        refunds.not_failed.sum(:amount)
                      end
      refunds_given + ledger_total(:store_credits)
    end

    # The part of {#refunded_total} the customer has actually got back: a
    # refund the provider has not confirmed yet is left out.
    def completed_refunded_total
      refunded_total - refunds_awaiting_provider_total
    end

    # Publishes return.refund_completed once the return's refunds are
    # settled: money went back as store credit or to the payment, and the
    # provider has answered every refund it accepted to answer later.
    #
    # The refund workflow calls it when it finishes, and the provider's webhook
    # after each answer, retries included. A refund still requested when the
    # workflow finishes leaves the return awaiting, and only a return awaiting
    # is completed by a webhook. A webhook that lands while the workflow is
    # still refunding a split-tender order therefore announces nothing, and the
    # event is never published twice.
    #
    # @param refund_finished [Boolean] true when the refund workflow calls it
    # @return [Boolean] whether this call published the event
    def complete_refund!(refund_finished: false)
      completed = with_lock do
        next false if refund_completion == 'published'
        next false unless refund_finished || refund_completion == 'awaiting'

        if refunds_awaiting_provider_total.positive?
          update_columns(refund_completion: 'awaiting', updated_at: Time.current)
          next false
        end
        next false unless refunded_total.positive?

        update_columns(refund_completion: 'published', updated_at: Time.current)
      end

      publish_event('return.refund_completed') if completed
      completed
    end

    def refundable_total
      refund_total - refunded_total
    end

    def display_refund_total
      Spree::Money.new(refund_total, currency: currency)
    end

    def display_refunded_total
      Spree::Money.new(refunded_total, currency: currency)
    end

    def display_refund_tax_total
      Spree::Money.new(refund_tax_total, currency: currency)
    end

    def display_delivery_refund_total
      Spree::Money.new(delivery_refund_total, currency: currency)
    end

    def taxed_lines
      return_line_items
    end

    # Settles the delivery given back as well as the items: the provider
    # writes the tax inside it as credit rows on the delivery lines.
    def settle_tax!(amounts: nil)
      super
      lines = delivery_lines.reload.to_a
      estimate_tax(lines, amounts: amounts) if lines.any?
    end

    def clear_tax!
      super
      Spree::TaxLine.post_sale.where(return_delivery_line_id: delivery_lines.select(:id)).delete_all
    end

    def credited_tax_total
      super + delivery_lines.sum(0.to_d, &:credited_tax_total)
    end

    private

    # Read the way {#refunded_total} reads the refunds, so a preloaded
    # association is not measured against a fresh query.
    def refunds_awaiting_provider_total
      if read_association_in_memory?(:refunds)
        refunds.select(&:requested?).sum(0.to_d, &:amount)
      else
        refunds.requested.sum(:amount)
      end
    end

    def ledger_total(association_name)
      rows = public_send(association_name)
      read_association_in_memory?(association_name) ? rows.sum(0.to_d, &:amount) : rows.sum(:amount)
    end
  end
end
