module Spree
  # A customer sends items back and gets different ones — a different size,
  # colour or product.
  #
  # A first-class record rather than a return item that happens to name a
  # replacement variant, so "all exchanges this month" and "every exchange
  # awaiting fulfillment" are ordinary queries.
  #
  # Transitions are workflows (docs/plans/6.0-returns-exchanges-claims.md).
  class Exchange < Spree.base_class
    has_prefix_id :exch

    has_spree_number prefix: 'EX'
    include Spree::ActedBy
    include Spree::NumberIdentifier
    include Spree::SingleStoreResource
    include Spree::HasStatus
    include Spree::HasCustomFields
    include Spree::Metadata
    include Spree::PostSale::Taxation

    publishes_lifecycle_events
    publishes_events :approved, :canceled, :fulfilled, :received, :requested

    has_status :requested, :approved, :received, :fulfilled, :canceled,
               default: :requested

    belongs_to :order, class_name: 'Spree::Order', inverse_of: :exchanges
    belongs_to :stock_location, class_name: 'Spree::StockLocation'
    belongs_to :reason, class_name: 'Spree::ReturnReason', optional: true, inverse_of: :exchanges
    acted_by :created_by

    # The change sets that restocked or shipped for it (docs/plans/6.1-order-change-substrate.md).
    has_many :order_changes, class_name: 'Spree::OrderChange', inverse_of: :exchange, dependent: :nullify
    has_many :exchange_line_items, class_name: 'Spree::ExchangeLineItem',
                                   dependent: :destroy, inverse_of: :exchange
    has_many :refunds, class_name: 'Spree::Refund', as: :originator, dependent: :nullify
    has_many :store_credits, class_name: 'Spree::StoreCredit', as: :originator, dependent: :nullify

    validates :exchange_line_items, presence: true, on: :create

    accepts_nested_attributes_for :exchange_line_items, allow_destroy: true

    delegate :currency, to: :order

    self.whitelisted_ransackable_attributes = %w[number status created_at]
    search_by :number
    self.whitelisted_ransackable_associations = %w[order reason]

    # Positive when the replacements cost more than what came back (the
    # customer owes the difference), negative when they cost less (a refund
    # is due).
    def price_difference
      exchange_line_items.sum(&:price_difference)
    end

    def display_price_difference
      Spree::Money.new(price_difference, currency: currency)
    end

    def taxed_lines
      exchange_line_items
    end

    # Webhook payloads carry the order, the reason and the lines, so a
    # storefront that sends its own emails can acknowledge a request without
    # a second call (docs/plans/6.3-returns-portal.md).
    def event_serializer_params
      super.merge(expand: %w[order reason exchange_line_items.original_variant exchange_line_items.new_variant])
    end

    private

    # The replacement is a sale of its own, taxed as the order would be today
    # rather than read off the original line, whose category it may not share.
    def estimate_tax(lines, amounts: nil)
      super
      order.tax_provider.estimate_replacement(order, lines, **order.tax_estimate_inputs)
    end
  end
end
