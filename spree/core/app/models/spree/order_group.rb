# frozen_string_literal: true

module Spree
  # N orders placed together as one customer checkout.
  #
  # Deliberately domain-neutral. Multi-vendor is its first consumer — a mixed
  # cart splits into one order per seller — but the same container serves
  # split-by-fulfillment-location, split-by-availability and B2B
  # split-by-company-location, none of which involve a seller. The seller
  # therefore lives on the child order and never here
  # (docs/plans/6.0-multi-vendor-marketplace.md, Decision 8).
  #
  # The group owns what the customer experienced once: the payment they made,
  # the addresses they entered, the contact email. Children own what varies per
  # seller: line items, fulfillments, totals, and their own money lines.
  #
  # Status is derived across the children rather than stored, because a column
  # would be a second source of truth for something the children already
  # answer, and it would need re-writing on every child transition.
  class OrderGroup < Spree.base_class
    has_prefix_id :ogrp

    include Spree::Metadata
    include Spree::SingleStoreResource
    # The same number rules an order follows — the group's number seeds its
    # children's, so a difference in case or length would show up between a
    # group and the orders named after it.
    include Spree::NumberIdentifier
    # A payment is validated and sized against whatever it was made against, so
    # the group has to answer the same store-credit questions a cart or an
    # order does — it is what the customer paid.
    include Spree::Purchase::StoreCredits

    # Shares the order counter rather than running one of its own: a group and
    # an order are both things a customer calls "my order", and two counters
    # behind one `R` prefix would eventually issue the same string for both.
    # In practice the split copies the number from the order it adopts, so this
    # only fires for a group created some other way.
    has_spree_number prefix: 'R', key: :order

    publishes_lifecycle_events
    publishes_events :completed, :resend_confirmation_email
    publishes_event :confirmation_sent, webhook: false
    self.event_payload_expands = %w[orders.custom_fields orders.items.custom_fields]

    #
    # Associations
    #
    belongs_to :customer, class_name: "::#{Spree.customer_class}", optional: true
    # The cart this group was completed from — unique, and the replay key that
    # makes a retried completion return this group instead of building another.
    belongs_to :cart, class_name: 'Spree::Cart', optional: true, inverse_of: :order_group

    # restrict_with_error, never cascade: these are completed orders, and a
    # container going away is not a reason to lose them.
    has_many :orders, class_name: 'Spree::Order', inverse_of: :order_group, dependent: :restrict_with_error
    has_many :payments, class_name: 'Spree::Payment', inverse_of: :order_group, dependent: :restrict_with_error
    has_many :payment_splits, through: :payments, class_name: 'Spree::PaymentSplit', source: :payment_splits

    # What the customer bought and the money hanging off it, reached through
    # the children that own it. A purchase-level reader is not a second source
    # of truth — it is the same rows, asked for as one basket, which is how the
    # customer's own confirmation has to describe them.
    has_many :line_items, through: :orders, class_name: 'Spree::LineItem', source: :line_items
    has_many :fulfillments, through: :orders, class_name: 'Spree::Fulfillment', source: :fulfillments
    has_many :discounts, through: :orders, class_name: 'Spree::Discount', source: :discounts
    has_many :fees, through: :orders, class_name: 'Spree::Fee', source: :fees

    # Brings the ship/bill pair with the shipping_address/billing_address
    # aliases every other purchase surface reads them by.
    #
    # Only the associations and aliases apply here. The concern's checkout
    # helpers — shipping_address_required?, assign_default_addresses! — are
    # about working an address out, and a group's addresses are copies made
    # when the checkout divided, so nothing asks it to. They also read digital
    # goods, which only a child can answer for.
    include Spree::Purchase::Addresses
    # What a marketplace asks about a group. Kept out of the class itself so
    # this stays the neutral primitive its other consumers need.
    include Spree::Marketplace::OrderGroup

    #
    # Validations
    #
    validates :currency, presence: true

    #
    # Scopes
    #
    self.whitelisted_ransackable_attributes = %w[number email currency created_at]
    self.whitelisted_ransackable_associations = %w[orders customer]

    extend Spree::DisplayMoney

    # What the customer was charged for the whole checkout, and what it was
    # charged for — the sums of what each child independently computed. Never
    # prorated downward: the children are the record, these are the roll-up,
    # and a gateway asking what it is charging for gets the whole basket
    # because the whole basket is what the one charge covers.
    #
    # Summed in Ruby rather than by SQL aggregate: anything reading these has
    # the children loaded already (a serializer renders them, a gateway call
    # reads four of these in a row), and an aggregate per figure would issue a
    # query each time even against rows sitting in memory.
    #
    # +tax_total+ is each child's own derivation rather than a column, summed
    # like the rest: asking the children keeps the group's answer the one they
    # gave, where re-deriving it here from the two halves above would be a
    # second way to reach the same figure.
    ROLLED_UP_TOTALS = %i[
      total item_total delivery_total additional_tax_total included_tax_total
      tax_total discount_total fee_total
    ].freeze

    ROLLED_UP_TOTALS.each do |figure|
      define_method(figure) do
        rolled_up_totals[figure]
      end
    end

    money_methods(*ROLLED_UP_TOTALS)
    money_methods :gift_card_total, :amount_due

    alias ship_total delivery_total

    # Where the checkout was made from, carried on the children because they
    # are what the checkout produced.
    #
    # @return [String, nil]
    def last_ip_address
      orders.first&.last_ip_address
    end

    # @return [String, nil]
    def locale
      orders.first&.locale
    end

    # @return [String, nil]
    def po_number
      orders.first&.po_number
    end

    # The custom fields the shopper filled in at checkout. The split copies
    # them onto every child order; a field only some children carry still
    # counts, and the first child's value wins where they differ.
    #
    # @return [Array<Spree::CustomField>] storefront-visible values only
    def storefront_custom_fields
      Spree::CustomField.storefront_visible.includes(Spree::CustomField.display_includes).
        where(resource_type: Spree::Order.polymorphic_name, resource_id: orders.select(:id)).
        order(:custom_field_definition_id, :resource_id).to_a.uniq(&:custom_field_definition_id)
    end

    # Who to address the purchase to, read off the addresses the checkout
    # copied onto the group — the same answer +Spree::Order#name+ gives, so a
    # customer-facing document greets them identically either way.
    #
    # @return [String, nil]
    def name
      (bill_address || ship_address)&.full_name
    end

    # The parcels this purchase actually ships in — not one per child order.
    # A parcel divided between sellers is counted once, because one box leaves
    # the warehouse however many orders its contents belong to. See
    # +Spree::FulfillmentGroup+ for why the two numbers differ.
    #
    # Ordered by child, so first-party goods lead and sellers follow in the
    # order the split filed them, and the same purchase reads the same way
    # twice.
    #
    # @return [Array<Spree::FulfillmentGroup>]
    def fulfillment_groups
      Spree::FulfillmentGroup.build_from(
        fulfillments.
          includes(:stock_location, { order: :seller }, { selected_delivery_rate: :delivery_method }).
          order(:order_id, :id)
      )
    end

    # What was bought that no parcel carries — a downloaded album, a gift card
    # sent by email. Without it a confirmation organised by parcel would list
    # everything the customer is waiting for and silently omit what they
    # already have.
    #
    # @param groups [Array<Spree::FulfillmentGroup>] the parcels, when the
    #   caller has already built them — rebuilding re-reads the fulfillments
    # @return [Array<Spree::LineItem>]
    def unfulfilled_line_items(groups = fulfillment_groups)
      line_items.to_a - groups.flat_map(&:line_items)
    end

    # What the customer paid with a gift card. Not rolled up from the children:
    # the group claims the payments at completion, so a child's own
    # +gift_card_total+ — which reads its payments — answers zero for every one
    # of them, and the confirmation would omit a deduction its total makes.
    #
    # @return [BigDecimal]
    def gift_card_total
      return 0.to_d if gift_card.nil?

      store_credit_ids = payments.store_credits.valid.pluck(:source_id)
      Spree::StoreCredit.where(id: store_credit_ids, originator: gift_card).sum(:amount)
    end

    # @return [String, nil] the group's fulfillment position, in the same
    #   vocabulary a single order uses, rolled up across children
    def fulfillment_status
      roll_up(orders.map(&:fulfillment_status)) do |statuses|
        # Canceled siblings do not make the group canceled — a recalled parcel
        # does not describe the purchase while another is still coming.
        live = statuses - ['canceled']
        next 'canceled' if live.empty?

        live.one? ? live.first : 'partial'
      end
    end

    # The payment is shared, but each child reports its own share of it — so
    # this rolls those up rather than reading the payment, and a checkout with
    # one seller shipped and another not says so.
    #
    # @return [String, nil]
    def payment_status
      roll_up(orders.map(&:payment_status))
    end

    #
    # The payment-owner contract. A payment reads these off whatever it was
    # made against — the group answers them by rolling up its children rather
    # than from columns of its own, since the children are the record of what
    # was sold and this is only the container they were bought in.
    #

    # @return [BigDecimal] completed payments on this group, less their refunds
    #
    # Reads the persisted rows rather than filtering the loaded association: a
    # payment still being validated is already held by `payments` (the
    # association is inverse_of this group), and counting it here would have the
    # group treat money it has not taken yet as settled — which is what
    # `max_amount` then subtracts from the total.
    def payment_total
      @payment_total ||= begin
        settled = payments.completed.to_a
        settled.sum(&:amount) - Spree::Refund.completed_or_unset.where(payment_id: settled.map(&:id)).sum(:amount)
      end
    end

    # Nothing to persist — payment_total is derived here — but the payment path
    # calls this after settling, so it must exist, and it must forget what it
    # last worked out or a settled payment would go unnoticed.
    #
    # @return [BigDecimal]
    def refresh_payment_total!
      forget_derived_money
      payment_total
    end

    # Drops the memoized roll-ups. Money moves through the children and their
    # payments, not through this record, so nothing here is dirtied by a write
    # that changes what it reports.
    def forget_derived_money
      @rolled_up_totals = nil
      @payment_total = nil
      # The figures are summed in Ruby off these associations, so dropping the
      # memo alone would recompute from the same stale rows — a payment that
      # settled after they were loaded would go unnoticed, which is the exact
      # case refresh_payment_total! exists to answer.
      return unless persisted?

      association(:payments).reset
      association(:orders).reset
    end

    # Refunds for goods that came back settle what was owed for them, as on
    # {Spree::Order#outstanding_balance}, so they do not count as uncollected.
    #
    # @return [BigDecimal] still to collect across the whole checkout
    def outstanding_balance
      total - payment_total - returned_items_refund_total
    end

    # @return [BigDecimal] what refunds for returns, claims and exchanges on
    #   this checkout's payments have given back
    def returned_items_refund_total
      Spree::Refund.for_returned_items.completed_or_unset.where(payment_id: payments.completed.select(:id)).sum(:amount)
    end

    # @return [Boolean]
    def paid?
      total.positive? && payment_total >= total
    end

    # The gift card this checkout was paid with, if any.
    #
    # A group holds no card of its own — the children carry it, each copied
    # from the one cart — so it answers with theirs. A payment method asks its
    # owner this when deciding whether it may be used, and the owner of a
    # grouped payment is this record.
    #
    # @return [Spree::GiftCard, nil]
    def gift_card
      orders.filter_map(&:gift_card).first
    end

    # A group only ever exists because a checkout finished, so it is completed
    # by construction. Store-credit reporting asks, to tell what was applied
    # from what could still be.
    #
    # @return [Boolean]
    def completed?
      true
    end

    def number_store
      store
    end

    private

    # One pass over the children for every figure, so reading four of them
    # costs what reading one does.
    def rolled_up_totals
      @rolled_up_totals ||= orders.to_a.each_with_object(Hash.new(BigDecimal(0))) do |order, totals|
        ROLLED_UP_TOTALS.each { |figure| totals[figure] += order.public_send(figure).to_d }
      end
    end

    # Collapses the children's answers into one word: nothing to say, the one
    # they agree on, or a mixture. What a mixture means is the caller's, since
    # only it knows which of its values absorb the others.
    #
    # @return [String, nil]
    def roll_up(statuses)
      statuses = statuses.compact.uniq
      return if statuses.empty?
      return statuses.first if statuses.one?

      block_given? ? yield(statuses) : 'partial'
    end
  end
end
