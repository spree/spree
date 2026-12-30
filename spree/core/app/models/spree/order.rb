
module Spree
  class Order < Spree.base_class
    include Spree::CSV::CustomFieldsHelper
    has_prefix_id :or  # Stripe: or_

    # Legacy free-text `channel` column was replaced by the `channel_id` FK
    # (see 6.0-order-routing.md). The string column stays in the DB so the
    # 5.4-to-5.5 backfill rake can read it; AR ignores it everywhere else.
    self.ignored_columns += ['channel']

    # What Orders::UpdateStatuses derives — the only writer of the column.
    PAYMENT_STATUSES = %w(none authorized partially_paid paid partially_refunded refunded overcharged voided).freeze
    # @deprecated legacy machine vocabulary; rows carrying it stay valid until
    #   the status migration rewrites them. Removed in 6.3.
    PAYMENT_STATES = %w(balance_due credit_owed failed paid void)
    FULFILLMENT_STATUSES = %w(backorder canceled partial unfulfilled fulfilled delivered pending ready shipped)
    # @deprecated legacy name — remove in 6.3 together with the 'shipped' value
    SHIPMENT_STATES = FULFILLMENT_STATUSES
    # @deprecated legacy machine vocabulary — line-item removability is
    #   completion-based since 6.0; removed in 6.3.
    LINE_ITEM_REMOVABLE_STATES = %w(cart address delivery payment confirm resumed)

    extend Spree::DisplayMoney

    include Spree::ActedBy
    include Spree::HasActivities
    include Spree::SingleStoreResource
    include Spree::SanitizableRichText
    include Spree::Purchase::Channel
    include Spree::Purchase::Company
    include Spree::Purchase::Freight
    include Spree::Purchase::QuantityRules
    include Spree::Purchase::PurchaseOrder
    include Spree::Purchase::Agent
    include Spree::Purchase::Market
    # The market the order was sold in, kept after that market is deleted:
    # its withdrawal period and return window still apply to the order.
    belongs_to :market, -> { with_deleted }, class_name: 'Spree::Market', inverse_of: :orders
    include Spree::Purchase::Currency
    include Spree::Purchase::Locale
    include Spree::Purchase::DigitalItems
    include Spree::Purchase::Taxation
    include Spree::Purchase::StoreCredits
    include Spree::Purchase::GiftCards
    include Spree::Purchase::LineItemCurrencies
    include Spree::Purchase::LineItemLookup
    include Spree::Purchase::PaymentProcessing
    include Spree::Purchase::Addresses
    include Spree::Purchase::Validations
    include Spree::Purchase::Totals
    include Spree::Purchase::Lifecycle
    include Spree::Purchase::DeprecatedAliases
    include Spree::Purchase::Warnings
    has_spree_number prefix: 'R'

    include Spree::NumberIdentifier

    publishes_lifecycle_events
    publishes_events :approved, :canceled, :delivered, :fulfilled, :paid, :placed,
                     :resend_confirmation_email, :resend_digital_links_email
    publishes_event :completed, deprecated_alias_of: 'order.placed'
    publishes_event :shipped, deprecated_alias_of: 'order.fulfilled'
    # Published once an email to the customer has left (docs/plans/6.1-order-timeline.md).
    publishes_events :confirmation_sent, :cancellation_sent, :digital_links_sent, webhook: false
    self.event_payload_expands = %w[custom_fields items.custom_fields]
    # A guest asked for a link to this order ("find my order"). Carries the
    # order token, a live credential, so it reaches only endpoints that name it.
    publishes_event :lookup_requested,
                    serializer: 'Spree::Api::V3::OrderLookupRequestedEventSerializer', credential: 'write_orders'
    include Spree::HasCustomFields
    # What the shopper filled in at checkout: the fields a seller sees on their order.
    has_many :storefront_writable_custom_fields, -> { includes(Spree::CustomField.display_includes).storefront_writable.storefront_visible },
             as: :resource, class_name: 'Spree::CustomField', inverse_of: false, dependent: nil
    include Spree::Metadata
    include Spree::HasExternalReferences
    include Spree::Searchable
    if defined?(Spree::Security::Orders)
      include Spree::Security::Orders
    end

    has_secure_token :token, length: 35

    has_spree_rich_text :internal_note

    money_methods :outstanding_balance, :item_total,           :adjustment_total,
                  :included_tax_total,  :additional_tax_total, :tax_total,
                  :delivery_total,      :discount_total,       :total,
                  :cart_promo_total,    :pre_tax_item_amount,  :pre_tax_total,
                  :payment_total,       :amount_due,           :fee_total,
                  :commission_amount_total, :commission_tax_total, :commission_total

    # Removes out-of-stock/discontinued items and populates warnings.
    # Returns self (reloaded if items were removed) with warnings set.
    # Captured before the call because removing items reloads the order, which
    # would drop warnings already recorded upstream.
    # @deprecated Only Carts can auto remove out of stock items
    def remove_out_of_stock_items!
      Spree::Deprecation.warn(
        'Spree::Order#remove_out_of_stock_items! is deprecated and will be removed in Spree 6.3. This method now works only on Spree::Cart objects'
      )

      existing_warnings = warnings
      result = Spree.cart_remove_out_of_stock_items_service.call(cart: self)
      return self unless result.success?

      order, _messages, new_warnings = result.value
      order.warnings = existing_warnings | (new_warnings || [])
      order
    end

    # Checkout-step introspection belongs to Spree::Cart
    # ({Spree::Purchase::CheckoutSteps}) since 6.0 — an order is past checkout
    # by definition. These bridges answer for an upgrader reaching for the
    # Spree 5 API on an order, rather than raising NoMethodError.
    #
    # The step list is data-driven, so it stays accurate here: the registry
    # computes it from the record's own predicates, all of which Order carries.
    # Where the checkout stands within that list is not, which is why the
    # readers below report a finished checkout.

    # @deprecated Checkout steps belong to Spree::Cart; removed in 6.3.
    def checkout_steps
      Spree::Deprecation.warn(
        'Spree::Order#checkout_steps is deprecated and will be removed in Spree 6.3. ' \
        'Checkout steps belong to Spree::Cart — ask the cart before it is completed.'
      )
      Spree::Checkout::Registry.step_names_for(self)
    end

    # @deprecated See {#checkout_steps}; removed in 6.3.
    def has_checkout_step?(step)
      Spree::Deprecation.warn(
        'Spree::Order#has_checkout_step? is deprecated and will be removed in Spree 6.3. ' \
        'Checkout steps belong to Spree::Cart — ask the cart before it is completed.'
      )
      step.present? && Spree::Checkout::Registry.step_names_for(self).include?(step.to_s)
    end

    # @deprecated See {#checkout_steps}; removed in 6.3.
    def checkout_step_index(step)
      Spree::Deprecation.warn(
        'Spree::Order#checkout_step_index is deprecated and will be removed in Spree 6.3. ' \
        'Checkout steps belong to Spree::Cart — ask the cart before it is completed.'
      )
      Spree::Checkout::Registry.step_names_for(self).index(step).to_i
    end

    # @deprecated See {#checkout_steps}; removed in 6.3. An order has no
    #   outstanding step, so this is always 'complete'.
    def current_checkout_step
      Spree::Deprecation.warn(
        'Spree::Order#current_checkout_step is deprecated and will be removed in Spree 6.3. ' \
        "An order is past checkout, so this is always 'complete'."
      )
      'complete'
    end

    # @deprecated See {#checkout_steps}; removed in 6.3.
    def final_checkout_step
      Spree::Deprecation.warn(
        'Spree::Order#final_checkout_step is deprecated and will be removed in Spree 6.3. ' \
        'Checkout steps belong to Spree::Cart — ask the cart before it is completed.'
      )
      Spree::Checkout::Registry.step_names_for(self).reject { |step| step == 'complete' }.last || 'address'
    end

    # @deprecated See {#checkout_steps}; removed in 6.3. Every step is behind
    #   an order, so this is the whole list bar 'complete'.
    def completed_checkout_steps
      Spree::Deprecation.warn(
        'Spree::Order#completed_checkout_steps is deprecated and will be removed in Spree 6.3. ' \
        "An order is past checkout, so every step bar 'complete' is behind it."
      )
      Spree::Checkout::Registry.step_names_for(self).reject { |step| step == 'complete' }
    end

    # lock_version (renamed from state_lock_version) drives the API's manual
    # optimistic concurrency (compare client-sent version, 409 on mismatch) —
    # Rails auto-locking must not raise on internal saves.
    self.lock_optimistically = false

    self.whitelisted_ransackable_associations = %w[fulfillments shipments customer created_by approver canceler promotions bill_address ship_address line_items store channel tags seller order_group]
    self.whitelisted_ransackable_attributes = %w[
      completed_at email number status payment_status payment_state fulfillment_status shipment_state delivery_total
      total item_total total_quantity considered_risky channel_id currency coupon_code customer_id seller_id
      order_group_id po_number market_id locale agent_user_agent
    ]
    self.whitelisted_ransackable_scopes = %w[complete incomplete refunded partially_refunded missing_invoice search]
    self.ransackable_scope_types = %w[complete incomplete refunded partially_refunded missing_invoice].index_with('boolean')

    # Two-state scope: see Spree::Base.ransack_flag for why the cast is done
    # inside the scope.
    def self.ransackable_scopes_skip_sanitize_args
      super | %w[missing_invoice]
    end

    # A seller never sees the buyer's email, and a company member filtering the
    # company's orders must not learn a colleague's; the risk flag and coupon
    # are back-office data. `search` matches on the email too.
    self.private_ransackable_attributes = {
      store: %w[email considered_risky coupon_code agent_user_agent],
      seller: %w[email considered_risky coupon_code agent_user_agent]
    }
    self.private_ransackable_scopes = {
      store: %w[search],
      seller: %w[search]
    }

    # Set to false on admin-initiated flows to suppress customer-facing emails.
    attr_accessor :notify_customer


    STATUSES = %w[draft placed canceled].freeze

    attribute :status, :string, default: 'draft'
    validates :status, inclusion: { in: STATUSES }

    # Orders belonging to the given seller. Passing nil selects the
    # operator's own sales, which on a store with no sellers is every order.
    scope :for_seller, ->(seller) { where(seller_id: seller.respond_to?(:id) ? seller.id : seller) }

    scope :drafts,         -> { where(status: 'draft') }
    scope :not_drafts,     -> { where.not(status: 'draft') }
    scope :placed_orders,  -> { where(status: 'placed') }
    scope :canceled_orders, -> { where(status: 'canceled') }

    acts_as_taggable_on :tags
    acts_as_taggable_tenant :store_id

    def tags=(tags)
      self.tag_list = tags
    end

    ASSOCIATED_CUSTOMER_ATTRIBUTES = [:customer_id, :email, :bill_address_id, :ship_address_id]


    belongs_to :customer, class_name: "::#{Spree.customer_class}", optional: true, autosave: true
    # The cart this order was completed from (unique — the completion
    # idempotency key). Backoffice draft orders have no cart.
    belongs_to :cart, class_name: 'Spree::Cart', optional: true, inverse_of: :order
    # The checkout this order was placed in, when it was placed alongside
    # others — one per seller on a marketplace. A single-seller or first-party
    # only checkout produces a bare order and no group.
    belongs_to :order_group, class_name: 'Spree::OrderGroup', optional: true, inverse_of: :orders
    # Whose sale this is. Nil on the operator's own goods, including the
    # first-party child of a mixed marketplace checkout.
    belongs_to :seller, class_name: 'Spree::Seller', optional: true
    acted_by :created_by, :approver, :canceler
    belongs_to :cancel_reason, class_name: 'Spree::OrderCancellationReason', optional: true, inverse_of: :orders

    belongs_to :preferred_stock_location, class_name: 'Spree::StockLocation', optional: true

    with_options dependent: :destroy do
      has_many :line_items, -> { order(:created_at) }, inverse_of: :order, class_name: 'Spree::LineItem'
      has_many :payments, class_name: 'Spree::Payment'
      has_many :payment_sessions, inverse_of: :order, class_name: 'Spree::PaymentSession'
      has_many :returns, -> { order(:created_at) }, inverse_of: :order, class_name: 'Spree::Return'
      has_many :exchanges, -> { order(:created_at) }, inverse_of: :order, class_name: 'Spree::Exchange'
      has_many :claims, -> { order(:created_at) }, inverse_of: :order, class_name: 'Spree::Claim'
      has_many :order_changes, -> { order(:created_at, :id) }, inverse_of: :order, class_name: 'Spree::OrderChange'
    end
    has_many :fulfillment_items, inverse_of: :order, class_name: 'Spree::FulfillmentItem'
    has_many :inventory_units, class_name: 'Spree::FulfillmentItem', inverse_of: :order, deprecated: true
    has_many :stock_reservations, class_name: 'Spree::StockReservation', inverse_of: :order, dependent: :destroy
    has_many :return_line_items, through: :returns, class_name: 'Spree::ReturnLineItem', source: :return_line_items
    has_many :variants, through: :line_items
    has_many :products, through: :variants
    # Every refund names the order it puts right — its own payments' refunds
    # stamp it automatically, and a refund against a payment shared by a split
    # checkout names the one child being refunded. Keyed on that column rather
    # than walked through payments, which a grouped order does not own.
    has_many :refunds, class_name: 'Spree::Refund', inverse_of: :order, dependent: :nullify
    # The other half of what this order gave back. A refund paid as store
    # credit writes no Spree::Refund row, so anything measuring what the
    # customer got back has to add the two ledgers.
    has_many :store_credit_refunds, class_name: 'Spree::StoreCredit', inverse_of: :refunded_order,
                                    foreign_key: :refunded_order_id, dependent: :nullify

    # Typed adjustment rows owned by this order (line-, fulfillment- and
    # order-level). See docs/plans/6.0-6.1-split-adjustments.md.
    # Sale rows only: the order's totals are re-summed from this association,
    # and tax given back on a return, claim or exchange is not tax charged.
    has_many :tax_lines, -> { sale }, class_name: 'Spree::TaxLine', dependent: :destroy, inverse_of: :order
    has_many :post_sale_tax_lines, -> { post_sale }, class_name: 'Spree::TaxLine', dependent: :destroy
    # delete, not destroy: the snapshot is readonly once written, and destroy
    # refuses readonly records. It has no dependents of its own.
    has_one :tax_identifier, class_name: 'Spree::TaxIdentifier', as: :owner,
                             dependent: :delete, inverse_of: :owner
    has_many :discounts, class_name: 'Spree::Discount', dependent: :destroy, inverse_of: :order
    has_many :fees, class_name: 'Spree::Fee', dependent: :destroy, inverse_of: :order

    # What the marketplace charged its sellers on this order. Off-order by
    # design: commission never reaches a total the customer pays, so this is a
    # ledger the order merely hosts. See docs/plans/6.0-multi-vendor-marketplace.md.
    has_many :commission_lines, class_name: 'Spree::CommissionLine', dependent: :destroy, inverse_of: :order

    # Invoices are records the law keeps for years, so an order holding one
    # cannot be destroyed (docs/plans/6.1-invoices-and-receipts.md).
    has_many :invoices, -> { order(:issued_on, :id) },
             class_name: 'Spree::Invoice', dependent: :restrict_with_error, inverse_of: :order
    has_many :invoice_requests, class_name: 'Spree::InvoiceRequest', dependent: :destroy, inverse_of: :order
    has_many :order_documents, -> { order(:created_at, :id) },
             class_name: 'Spree::OrderDocument', dependent: :destroy, inverse_of: :order

    # This order's share of the payments made against its group. Empty on an
    # ungrouped order, whose payments are its own (see #settlement_payments).
    has_many :payment_splits, class_name: 'Spree::PaymentSplit', dependent: :destroy, inverse_of: :order

    has_many :line_item_tax_lines, through: :line_items, source: :tax_lines
    has_many :line_item_discounts, through: :line_items, source: :discounts

    has_many :order_promotions, class_name: 'Spree::OrderPromotion'
    has_many :promotions, through: :order_promotions, class_name: 'Spree::Promotion'

    has_many :fulfillments, -> { order(:created_at, :id) }, class_name: 'Spree::Fulfillment', dependent: :destroy, inverse_of: :order do
      def states
        pluck(:status).uniq
      end
    end
    has_many :fulfillment_tax_lines, through: :fulfillments, source: :tax_lines
    has_many :fulfillment_discounts, through: :fulfillments, source: :discounts

    alias items line_items
    # Legacy names — removed in 6.3 (real names: fulfillments, delivery_total,
    # fulfillment_status since 6.0)
    has_many :shipments, class_name: 'Spree::Fulfillment', inverse_of: :order, deprecated: true
    alias_attribute :shipment_state, :fulfillment_status
    # Deprecated alias — the column is payment_status since 6.0; remove in 6.3.
    alias_attribute :payment_state, :payment_status

    delegate :has_markets?, to: :store, prefix: true

    accepts_nested_attributes_for :line_items
    accepts_nested_attributes_for :payments, reject_if: :credit_card_nil_payment?
    accepts_nested_attributes_for :fulfillments
    # @deprecated legacy writer — removed in 6.3
    alias shipments_attributes= fulfillments_attributes=

    before_create :link_by_email
    before_update :ensure_updated_fulfillments, :homogenize_line_item_currencies, if: :currency_changed?
    # Record-state deletion eligibility is enforced here, not in ability rules —
    # secret-key API requests never consult CanCanCan (Axis A/B split,
    # docs/plans/decisions.md 2026-08-05).
    before_destroy :ensure_can_be_deleted

    # Shared money/quantity validations live in Spree::Purchase::Validations;
    # only order-specific rules stay here.
    validates :email, presence: true, unless: :draft?
    # On change or placement only, so placed orders with an address an older pattern accepted stay saveable.
    validates :email, length: { maximum: 254 }, email: true, allow_blank: true,
                      if: -> { will_save_change_to_email? || will_save_change_to_status?(to: 'placed') }
    validates :payment_status,     inclusion: { in: PAYMENT_STATUSES | PAYMENT_STATES, allow_blank: true }
    validates :fulfillment_status, inclusion: { in: FULFILLMENT_STATUSES, allow_blank: true }

    # @deprecated Both warn and run the full recalculation; use
    #   {#recalculate_totals!}. Removed in 6.3.
    delegate :update_totals, :persist_totals, to: :updater
    delegate :merge!, to: :merger
    delegate :first_name, :last_name, to: :bill_address, prefix: true, allow_nil: true

    # @deprecated The delegated names follow the renamed address columns since
    #   6.0; removed in 6.3.
    alias bill_address_firstname bill_address_first_name
    alias bill_address_lastname bill_address_last_name

    class_attribute :update_hooks
    self.update_hooks = Set.new

    scope :created_between, ->(start_date, end_date) { where(created_at: start_date..end_date) }
    scope :completed_between, ->(start_date, end_date) { where(completed_at: start_date..end_date) }
    scope :complete, -> { where.not(completed_at: nil) }
    scope :incomplete, -> { where(completed_at: nil) }
    # Placed orders, and orders a checkout created that it has not placed yet.
    # A split leaves its cart on the group, so a draft whose sibling is
    # already placed is one still being completed too.
    scope :placed_or_checking_out, lambda {
      complete.
        or(drafts.where.not(cart_id: nil)).
        or(drafts.where(order_group_id: Spree::Order.complete.where.not(order_group_id: nil).select(:order_group_id)))
    }
    scope :canceled, -> { where(status: 'canceled') }
    scope :not_canceled, -> { where.not(status: 'canceled') }
    # Nil-tolerant channel filter for optional scoping (nil means all channels).
    scope :for_channel, ->(channel) { channel ? where(channel_id: channel.id) : all }
    scope :ready_to_ship, -> { where(fulfillment_status: %w[unfulfilled]) }
    scope :partially_shipped, -> { where(fulfillment_status: %w[partial]) }
    scope :not_shipped, -> { where(fulfillment_status: %w[unfulfilled partial]) }
    scope :shipped, -> { where(fulfillment_status: %w[fulfilled delivered shipped]) }
    scope :refunded, -> { where(payment_status: 'refunded') }
    scope :partially_refunded, -> { where(payment_status: 'partially_refunded') }
    # Placed and paid, with no invoice or receipt yet: what an operator chases
    # sellers for. Derived rather than stored, so an upload clears it.
    # As a filter it has two sides: `false` lists the orders that have one.
    scope :missing_invoice, lambda { |*values|
      invoiced = Spree::Invoice.sale_documents.where(Spree::Invoice.arel_table[:order_id].eq(arel_table[:id])).arel.exists
      case Spree::Base.ransack_flag(*values)
      when true then where(status: 'placed', payment_status: %w[paid partially_refunded overcharged]).where(invoiced.not)
      when false then where(invoiced)
      else all
      end
    }
    scope :with_deleted_bill_address, -> { joins(:bill_address).where.not(Address.table_name => { deleted_at: nil }) }
    scope :with_deleted_ship_address, -> { joins(:ship_address).where.not(Address.table_name => { deleted_at: nil }) }

    # shows completed orders first, by their completed_at date, then uncompleted orders by their created_at
    scope :reverse_chronological, -> { order(Arel.sql('spree_orders.completed_at IS NULL'), completed_at: :desc, created_at: :desc) }

    def self.search(query)
      # Ransack passes `true` when the scope is called as a bare flag (`q[search]=1`)
      return none unless query.is_a?(String) && query.present?

      sanitized_query = sanitize_query_for_search(query)

      query_pattern = "%#{sanitized_query}%"

      conditions = []
      conditions << arel_table[:number].lower.matches(query_pattern)
      # An accountant holds one reference or the other — ours or their own
      # purchase order — and both have to find the same transaction.
      conditions << arel_table[:po_number].lower.matches(query_pattern)

      conditions << search_condition(Spree::Address, :first_name, sanitized_query)
      conditions << search_condition(Spree::Address, :last_name, sanitized_query)

      full_name = NameOfPerson::PersonName.full(sanitized_query)

      if full_name.first.present? && full_name.last.present?
        conditions << search_condition(Spree::Address, :first_name, full_name.first)
        conditions << search_condition(Spree::Address, :last_name, full_name.last)
      end

      # The exact match goes through the model, so it still finds an order in
      # an app that encrypts email, where SQL only ever sees ciphertext.
      left_joins(:bill_address).where(email: query).
        or(left_joins(:bill_address).where(arel_table[:email].lower.eq(query.downcase))).
        or(where(conditions.reduce(:or)))
    end

    # Find an order by prefixed ID first, falling back to number, then integer id for backwards compatibility
    # @param param [String] the prefixed ID, number, or integer id to search for
    # @return [Spree::Order, nil] the found order or nil
    def self.find_by_param(param)
      return nil if param.blank?

      # Try prefixed ID first (new format)
      if param.to_s.include?('_')
        decoded = decode_prefixed_id(param)
        order = find_by(id: decoded) if decoded
        return order if order
      end

      # Try number (legacy format)
      order = find_by(number: param)
      return order if order

      # Fall back to id (numeric legacy format) - only if param looks like an integer
      find_by(id: param) if param.to_s.match?(/\A\d+\z/)
    end

    # Find an order by prefixed ID first, falling back to number, then integer id for backwards compatibility
    # Raises ActiveRecord::RecordNotFound if not found
    # @param param [String] the prefixed ID, number, or integer id to search for
    # @return [Spree::Order] the found order
    # @raise [ActiveRecord::RecordNotFound] if order not found
    def self.find_by_param!(param)
      find_by_param(param) || raise(ActiveRecord::RecordNotFound.new("Couldn't find Order with param=#{param}"))
    end

    # Use this method in other gems that wish to register their own custom logic
    # that should be called after Order#update
    def self.register_update_hook(hook)
      Spree::Deprecation.warn('Order.register_update_hook is deprecated and will be removed in Spree 6.3')
      update_hooks.add(hook)
    end

    # Sum of the eligible promotion adjustments applied to the order itself
    # (whole-order discounts created by Promotion::Actions::CreateAdjustment,
    # distributed proportionally across line items), as opposed to promotions
    # applied to individual line items or fulfillments. Zero or negative.
    #
    # @return [BigDecimal]
    def order_level_promo_total
      discounts.promotion.where(promotion_action_id: promotion_actions_of_scope(:order)).sum(:amount)
    end

    # Promotion actions of the given discount scope, covering both the 6.0
    # class names and the legacy STI names still present in the type column
    # until the 6.3 data migration.
    def promotion_actions_of_scope(scope)
      Spree::PromotionAction.where(type: Spree::PromotionAction.types_for_discount_scope(scope))
    end

    # Returns the subtotal used for analytics integrations
    # It's a sum of the item total and the promo total
    # @return [Float] a JSON number, as analytics providers expect
    def analytics_subtotal
      (item_total + line_items.sum(:discount_total)).to_f
    end





    def draft?
      status == 'draft'
    end

    def placed?
      status == 'placed'
    end

    def canceled?
      status == 'canceled'
    end

    # An order's timeline starts when it is placed; a draft has none.
    def records_activity?
      completed_at.present?
    end

    # @deprecated machine vocabulary — data-derived bridge for the 6.0
    #   transition, removed in 6.3. An order is "cart-like" while a draft
    #   with no checkout data.
    def cart?
      draft? && !completed? && email.blank? && ship_address_id.blank?
    end

    # Derived, not stored (Decision 8): some but not all fulfillments canceled.
    def partially_canceled?
      !canceled? && fulfillments.canceled.any? && fulfillments.not_canceled.any?
    end

    # Checks if the order is fully refunded
    # @return [Boolean]
    def order_refunded?
      return false if total_quantity.zero?
      return false if refunds_total.zero?

      payment_state.in?(%w[void failed]) || refunds_total == total_minus_store_credits - additional_tax_total.abs
    end

    def refunds_total
      return refunds.select(&:completed?).sum(0.to_d, &:amount) if read_association_in_memory?(:refunds)

      refunds.completed_or_unset.sum(:amount)
    end

    # Checks if the order is partially refunded
    # @return [Boolean]
    def partially_refunded?
      return false if total_quantity.zero?
      return false if payment_state.in?(%w[void failed]) || refunds.empty?
      # A refund only requested or failed has given nothing back yet.
      return false unless refunds_total.positive?

      refunds_total < total_minus_store_credits - additional_tax_total.abs
    end

    # The store's own return window for this order in days — merchant policy,
    # counted from completion, set per market because consumer law is
    # regional. Nil means no limit.
    #
    # @return [Integer, nil]
    def return_window_days
      (market || Spree::Market.new).preferred_return_window_days
    end

    # When the store's return window closes for customers. Staff may still
    # open a return afterwards; see Spree::Returns::EligibilityValidator.
    #
    # @return [ActiveSupport::TimeWithZone, nil] nil when the order is not
    #   complete or the window has no limit
    def return_window_ends_at
      days = return_window_days
      return nil if completed_at.nil? || days.nil?

      completed_at + days.days
    end

    # What a customer would be told if they asked to return something now.
    # Memoized per instance: the order and each of its fulfillments read it
    # during one serialization.
    #
    # @return [Spree::Returns::Eligibility]
    def returns_eligibility
      @returns_eligibility ||= Spree::Returns::Eligibility.new(self)
    end

    # When the buyer's statutory right of withdrawal expires — the EU
    # cooling-off period (Consumer Rights Directive 2011/83/EU Art. 9).
    #
    # Derived rather than stored, because the clock starts when the buyer takes
    # physical possession: a value written at placement would be wrong the
    # moment a parcel arrived.
    #
    # Nil until the last live parcel is delivered. Counting from completion
    # instead would expire the deadline before the statutory period had even
    # begun — the buyer would be told their right had run out while they were
    # still waiting for the goods. A right whose start has not happened yet has
    # no end date to report.
    #
    # @return [ActiveSupport::TimeWithZone, nil] nil when the market grants no
    #   withdrawal right, the order is not complete, or delivery is outstanding
    def withdrawal_period_ends_at
      return nil unless withdrawal_right_applies?

      started_at = withdrawal_period_starts_at
      return nil if started_at.nil?

      started_at + withdrawal_period_days.days
    end

    # Whether the buyer may still withdraw.
    #
    # True while delivery is outstanding: the right cannot have lapsed before
    # it started, so an order still in transit is always within its period even
    # though no deadline can be named yet.
    #
    # A canceled order is not: withdrawal is how a buyer ends a contract that
    # is still standing, and cancellation has already ended this one. Without
    # the guard, cancellation empties the live fulfillments, no start date can
    # be found, and the open-ended reading above would keep the order reporting
    # itself as withdrawable forever.
    #
    # @return [Boolean]
    def within_withdrawal_period?
      return false unless withdrawal_right_applies?

      deadline = withdrawal_period_ends_at
      # No deadline yet means nothing has been delivered, so the clock that
      # would end the right has not started.
      deadline.nil? || deadline.future?
    end

    # Whether a statutory right to withdraw exists on this order at all. A
    # cancelled order has already ended the contract the right would end, and
    # a market that sets no period grants none. Stated once because both
    # readers above need the same answer.
    def withdrawal_right_applies?
      completed? && !canceled? && withdrawal_period_days.present?
    end

    # The moment the cooling-off period starts: receipt of the goods. The
    # Consumer Rights Directive treats an order delivered in instalments as
    # received when the LAST one arrives, so a partly-delivered order has not
    # started its clock at all — reading the max over the delivered subset
    # would start it at the first parcel and could expire the right while the
    # buyer is still waiting for the rest.
    #
    # @return [ActiveSupport::TimeWithZone, nil] nil until every parcel that is
    #   still live has been delivered
    def withdrawal_period_starts_at
      live = fulfillments.reject(&:canceled?)
      return nil if live.empty?

      received = live.map { |fulfillment| withdrawal_receipt_of(fulfillment) }
      return nil if received.any?(&:blank?)

      received.max
    end

    # When one fulfillment counts as received.
    #
    # Digital content has no delivery event and no carrier to report one, so
    # waiting for `delivered_at` would leave a mixed order's clock stopped
    # forever — the physical parcel arrives and the deadline never appears.
    # The Directive treats digital content differently from goods anyway
    # (Art. 16(m)); handing it over is the moment it reaches the buyer.
    #
    # @param fulfillment [Spree::Fulfillment]
    # @return [ActiveSupport::TimeWithZone, nil]
    def withdrawal_receipt_of(fulfillment)
      return fulfillment.delivered_at || fulfillment.fulfilled_at if fulfillment.digital?

      fulfillment.delivered_at
    end

    # @return [Integer, nil] nil where no market says otherwise — a statutory
    #   notice is not something to assume on an order with no region attached
    def withdrawal_period_days
      market&.preferred_withdrawal_period_days
    end

    # Indicates whether or not the user is allowed to proceed to checkout.
    # Currently this is implemented as a check for whether or not there is at
    # least one LineItem in the Order.  Feel free to override this logic in your
    # own application if you require additional steps before allowing a checkout.
    def checkout_allowed?
      line_items.exists?
    end

    def email_required?
      !draft?
    end


    # Check if the shipping address is a quick checkout address
    # quick checkout addresses are incomplete as wallet providers like Apple Pay and Google Pay
    # do not provide all the address fields until the checkout is completed (confirmed) on their side
    # @return [Boolean]
    def quick_checkout?
      shipping_address.present? && shipping_address.quick_checkout?
    end

    # Check if quick checkout is available for this order
    # Either fully digital or not digital at all
    # @return [Boolean]
    def quick_checkout_available?
      payment_required? && fulfillments.count <= 1 && (digital? || !some_digital? || !delivery_step_required?)
    end

    # Check if quick checkout requires an address collection
    # @return [Boolean]
    def quick_checkout_require_address?
      shipping_address_required?
    end

    # @deprecated Use {#recalculate_totals!} for money and {#update_statuses!}
    #   for payment/fulfillment statuses; removed in 6.3.
    def updater
      @updater ||= Spree.order_updater.new(self)
    end

    # Recomputes and persists money totals (item, tax, promotion, delivery)
    # and derived item counts. Convenience for
    # {Spree::Orders::RecalculateTotals}.
    def recalculate_totals!
      Spree.order_recalculate_totals_workflow.call(order: self)
    end

    # Derives and persists payment_status / fulfillment_status from the
    # order's payment, refund and fulfillment records. Convenience for
    # {Spree::Orders::UpdateStatuses}, the sole status writer.
    def update_statuses!
      Spree.order_update_statuses_service.call(order: self)
    end

    # @deprecated Use {Spree::Carts::Merge}; removed in 6.3.
    def merger
      @merger ||= Spree::OrderMerger.new(self)
    end


    def allow_cancel?
      return false if !completed? || canceled?

      fulfillment_status.nil? || %w{unfulfilled backorder canceled}.include?(fulfillment_status)
    end
    alias can_cancel? allow_cancel?

    def all_inventory_units_returned?
      inventory_units.all?(&:returned?)
    end

    # Associates the specified user with the order.
    # Delegates to {Spree::Carts::Associate} service.
    #
    # @param customer [Spree.customer_class] the customer to associate with the order
    # @param override_email [Boolean] whether to override the order email with the customer's email
    # @return [Spree::ServiceModule::Result]
    def associate_customer!(customer, override_email = true)
      Spree.cart_associate_service.call(guest_cart: self, customer: customer, override_email: override_email)
    end

    def disassociate_customer!
      nullified_attributes = ASSOCIATED_CUSTOMER_ATTRIBUTES.index_with(nil)

      update!(nullified_attributes)
    end

    # @deprecated Use {#disassociate_customer!}; removed in 6.3.
    def disassociate_user!
      Spree::Deprecation.warn('Spree::Order#disassociate_user! is deprecated and will be removed in Spree 6.3. Use #disassociate_customer! instead.')
      disassociate_customer!
    end

    # Re-estimates tax through the configured provider (writes TaxLine rows
    # with replace-all semantics).
    def create_tax_charge!
      tax_provider.estimate(self, **tax_estimate_inputs)
    end

    def create_shipment_tax_charge!
      tax_provider.estimate(self, fulfillments.to_a, **tax_estimate_inputs) if fulfillments.any?
    end

    # Re-prices every line from the catalog.
    #
    # A completed order's money is frozen — re-pricing would rewrite what the
    # customer was actually charged — so this refuses rather than reporting a
    # success it did not deliver. Post-placement price changes belong to the
    # order-change substrate (docs/plans/6.1-order-change-substrate.md).
    #
    # @raise [RuntimeError] when the order is already completed
    # @return [void]
    def update_line_item_prices!
      raise 'cannot re-price a completed order' if completed?

      transaction do
        line_items.reload.each(&:update_price)
        save!
      end
    end

    # Refunds are netted out of payment_total by Spree::Carts::RecalculateTotals,
    # which is right for money handed back for nothing. A refund for goods that
    # came back on a return, claim or exchange also settles what the customer
    # owed for them, so it is added back here — the job the legacy
    # reimbursement total did. Without it every refunded return read as a
    # balance due, and the payment dialog offered to charge it again.
    def outstanding_balance
      if canceled?
        -1 * payment_total
      else
        total - payment_total - returned_items_refund_total
      end
    end

    # What refunds for returns, claims and exchanges have given back. Read off
    # loaded refunds when a list preloaded them, as {#refunds_total} is, since
    # every order serializer asks for it.
    #
    # @return [BigDecimal]
    def returned_items_refund_total
      if read_association_in_memory?(:refunds)
        return refunds.select { |refund| refund.for_returned_items? && refund.completed? }.sum(0.to_d, &:amount)
      end

      refunds.for_returned_items.completed_or_unset.sum(:amount)
    end


    # The payments that settle this order.
    #
    # An order placed in a split checkout has none of its own: the customer
    # made one payment for the whole basket, against the group. Anything asking
    # what money exists for this order — capture on dispatch, refunds, the
    # admin payments panel — reads it here, and reads its own share of it from
    # {#payment_splits}.
    #
    # @return [ActiveRecord::Relation<Spree::Payment>]
    def settlement_payments
      order_group_id.present? ? order_group.payments : payments
    end

    # What has been captured against this order, net of refunds.
    #
    # Read from the share rows rather than the +payment_total+ they are summed
    # into, since a caller about to move money needs what they say now.
    #
    # @return [BigDecimal]
    def net_captured_total
      return payment_total unless grouped?

      payment_splits.sum(&:net_captured_amount)
    end

    # Payments still to be collected for this order, wherever they live.
    #
    # @return [ActiveRecord::Relation<Spree::Payment>, Array<Spree::Payment>]
    def settlement_pending_payments
      grouped? ? settlement_payments.pending : pending_payments
    end

    # @return [Boolean] whether this order was placed alongside others in one
    #   checkout, and therefore shares their payment
    def grouped?
      order_group_id.present?
    end

    # This order and any placed alongside it in the same checkout.
    #
    # The set anything counting *checkouts* rather than orders works from — a
    # promotion's usage limit, for one, which must not be spent several times
    # over because a basket happened to span several sellers.
    #
    # @return [Array<Integer>]
    def sibling_order_ids
      return [id] unless grouped?

      order_group.orders.ids
    end

    # This order's share of one payment made against its group.
    #
    # @param payment [Spree::Payment]
    # @return [Spree::PaymentSplit, nil]
    def payment_split_for(payment)
      payment_splits.find_by(payment_id: payment.id)
    end

    def name
      if (address = bill_address || ship_address)
        address.full_name
      end
    end

    # Whether completed payments, less what was refunded from them, cover the
    # total. Read from the payment rows rather than +payment_total+, which the
    # status subscriber writes only once the payment event is dispatched, so
    # it lags a payment that settled moments ago.
    #
    # @return [Boolean]
    def settled_in_full?
      return false unless total.to_d.positive?

      completed = payments.completed
      settled = completed.sum(:amount) - Spree::Refund.completed_or_unset.where(payment_id: completed.select(:id)).sum(:amount)
      settled >= total.to_d
    end

    def full_name
      @full_name ||= if customer.present? && customer.name.present?
                       customer.full_name
                     else
                       billing_address&.full_name || email
                     end
    end

    # Returns the payment method for the order
    #
    # @return [Spree::PaymentMethod] the payment method for the order
    def payment_method
      payments.valid.not_store_credits.first&.payment_method
    end

    # Returns the payment source for the order
    #
    # @return [Spree::PaymentSource] the payment source for the order
    def payment_source
      payments.valid.not_store_credits.first&.source
    end

    # Returns the backordered variants for the order
    #
    # @return [Array<Spree::Variant>] the backordered variants for the order
    def backordered_variants
      variants.
        where(track_inventory: true).
        joins(:stock_levels, :product).
        where(Spree::StockLevel.table_name => { backorderable: true }).
        where("#{Spree::StockLevel.table_name}.count_on_hand - #{Spree::StockLevel.table_name}.allocated_count <= ?", 0)
    end

    def can_ship?
      placed?
    end

    def uneditable?
      completed? || canceled?
    end

    # Finalizes an in progress order after checkout is complete.
    # Called after transition to complete state when payments will have been processed
    # @deprecated Completion lives in {Spree::Orders::Complete} (checkout
    #   reaches it through +Spree.carts_complete_workflow+). Removed in 6.3.
    def finalize!
      Spree::Deprecation.warn(
        'Spree::Order#finalize! is deprecated and will be removed in Spree 6.3. ' \
        'Completion runs through Spree.order_complete_workflow (Spree::Orders::Complete).'
      )
      # Only a checkout has already run the checks; a staff draft still needs
      # them, including the recount of rationed promotions under their lock.
      Spree.order_complete_workflow.call(order: self, payment_pending: true, validated: cart_id.present?)
    end

    def fulfill!
      save!
      update_statuses!
    end



    def insufficient_stock_lines
      line_items.select(&:insufficient_stock?)
    end

    ##
    # Check to see if any line item variants are discontinued.
    # If so add error and restart checkout.
    # @deprecated Completion validation lives in
    #   {Spree::Checkout::DefaultRequirements} (the +discontinued+ stock
    #   error). Removed in 6.3.
    def ensure_line_item_variants_are_not_discontinued
      Spree::Deprecation.warn(
        'Spree::Order#ensure_line_item_variants_are_not_discontinued is deprecated and will be removed in Spree 6.3. ' \
        'Completion validation lives in Spree::Checkout::Requirements.'
      )
      if line_items.any? { |li| !li.variant || li.variant.discontinued? }
        errors.add(:base, :discontinued_variants_present, message: I18n.t('spree.discontinued_variants_present'))
        false
      else
        true
      end
    end

    # @deprecated Completion validation lives in
    #   {Spree::Checkout::DefaultRequirements} (the +out_of_stock+ stock
    #   error). Removed in 6.3.
    def ensure_line_items_are_in_stock
      Spree::Deprecation.warn(
        'Spree::Order#ensure_line_items_are_in_stock is deprecated and will be removed in Spree 6.3. ' \
        'Completion validation lives in Spree::Checkout::Requirements.'
      )
      if insufficient_stock_lines.present?
        errors.add(:base, :insufficient_stock_lines_present, message: I18n.t('spree.insufficient_stock_lines_present'))
        false
      else
        true
      end
    end

    def use_all_coupon_codes
      Spree::Deprecation.warn(
        'Spree::Order#use_all_coupon_codes is deprecated and will be removed in Spree 6.3. Use Spree::CouponCodes::CouponCodesHandler instead.'
      )
      Spree::CouponCodes::CouponCodesHandler.new(order: self).use_all_codes
    end

    normalizes :coupon_code, with: ->(code) { code.to_s.strip.downcase.presence }

    def can_add_coupon?
      Spree::Deprecation.warn(
        'Spree::Order#can_add_coupon? is deprecated and will be removed in Spree 6.3. Use Spree::Promotion.order_activatable? instead.'
      )
      Spree::Promotion.order_activatable?(self)
    end

    def shipped?
      %w(partial shipped fulfilled delivered).include?(fulfillment_status)
    end

    # True when every fulfillment has left the merchant's hands — the signal
    # order.fulfilled publishes on. `delivered` counts: it is downstream of
    # fulfilled, so a delivered order must not read as un-fulfilled.
    def fully_fulfilled?
      fulfillments.fulfilled_or_delivered.size == fulfillments.size
    end

    # True when every fulfillment reached confirmed receipt — the signal
    # order.delivered publishes on.
    def fully_delivered?
      total = fulfillments.size
      total.positive? && fulfillments.delivered.size == total
    end

    # @deprecated Use {#fully_fulfilled?}; removed in 6.3.
    def fully_shipped?
      Spree::Deprecation.warn('Spree::Order#fully_shipped? is deprecated and will be removed in Spree 6.3. Use #fully_fulfilled? instead.')
      fully_fulfilled?
    end

    # @param keep_selection [Boolean] false when the destination changed, so
    #   the new proposals start from the default rate
    def rebuild_fulfillments!(keep_selection: true)
      # A placed order's delivery was charged at placement; re-pricing it
      # belongs to the post-placement edit path, not to a rebuild.
      unless completed?
        previous_selections = keep_selection ? fulfillments.selected_rates_by_stock_location : {}
      end

      discounts.for_fulfillments.delete_all
      tax_lines.for_fulfillments.delete_all
      fees.for_fulfillments.delete_all

      shipment_ids = fulfillments.map(&:id)
      DeliveryRate.where(fulfillment_id: shipment_ids).delete_all
      # A connector's key for a fulfillment that is going away would otherwise
      # outlive it and block the key from naming the rebuilt one.
      Spree::ExternalReference.where(resource_type: Spree::Fulfillment.name, resource_id: shipment_ids).delete_all if shipment_ids.any?

      fulfillments.delete_all

      # Inventory Units which are not associated to any shipment (unshippable)
      # and are not returned or shipped should be deleted
      fulfillment_items.on_hand_or_backordered.delete_all

      self.fulfillments = order_routing_strategy.for_allocation.map do |package|
        package.to_fulfillment.tap do |fulfillment|
          fulfillment.address_id = ship_address_id
          fulfillment.carry_over_selection(previous_selections.fetch(fulfillment.stock_location_id, [])) if previous_selections
        end
      end
    end

    # Resolves the routing strategy from the channel override first, then the
    # store default. Only a registered Spree::OrderRouting::Strategy::Base
    # subclass is used; any other value (an unregistered/typo'd class, or a
    # strategy that was unregistered after being persisted) is logged and
    # skipped rather than raised, falling back to the default Rules strategy so
    # a misconfiguration can't take down cart display or checkout.
    #
    # @return [Spree::OrderRouting::Strategy::Base]
    def order_routing_strategy
      klass = valid_order_routing_strategy_class(channel&.preferred_order_routing_strategy) ||
              valid_order_routing_strategy_class(store.preferred_order_routing_strategy) ||
              Spree::OrderRouting::Strategy::Rules

      klass.new(order: self)
    end

    # Cascade for the `preferred_location` rule kind. Channel and B2B sources
    # are layered in by their respective plans.
    #
    # @return [Integer, nil]
    def inferred_preferred_stock_location_id
      preferred_stock_location_id.presence ||
        created_by&.try(:preferred_stock_location_id)
    end

    # Returns the total weight of the inventory units in the order
    # This is used to calculate the shipping rates for the order
    #
    # @return [BigDecimal] the total weight of the inventory units in the order
    def total_weight
      @total_weight ||= line_items.joins(:variant).includes(:variant).map(&:item_weight).sum
    end

    # Returns line items that have no delivery rates
    #
    # Deliberately not memoized: callers destroy fulfillments between reads
    # (see {#ensure_available_delivery_rates}), so a cached value would
    # describe fulfillments that no longer exist.
    #
    # @return [Array<Spree::LineItem>]
    def line_items_without_delivery_rates
      fulfillments.map do |fulfillment|
        fulfillment.manifest.map(&:line_item) if fulfillment.delivery_rates.blank?
      end.flatten.compact
    end

    # @deprecated Use {#line_items_without_delivery_rates}; removed in 6.3.
    def line_items_without_shipping_rates
      Spree::Deprecation.warn(
        'Spree::Order#line_items_without_shipping_rates is deprecated and will be removed in Spree 6.3. ' \
        'Use #line_items_without_delivery_rates instead.'
      )
      line_items_without_delivery_rates
    end

    # Checks if all line items cannot be shipped
    #
    # @returns Boolean
    def all_line_items_invalid?
      line_items_without_delivery_rates.size == line_items.count
    end

    def apply_free_shipping_promotions
      Spree::PromotionHandler::FreeShipping.new(self).activate
      recalculate_totals!
    end

    # Applies user promotions when login after filling the cart
    def apply_unassigned_promotions
      ::Spree::PromotionHandler::Cart.new(self).activate
    end

    # Rebuilds stale fulfillments from the current items, keeping the chosen
    # rates. The first ones are Spree::Orders::BuildFulfillments' to build.
    def ensure_updated_fulfillments
      if fulfillments.any? && !completed?
        rebuild_fulfillments!

        # Nothing here saves the order, so its update event is published by hand.
        # After the outermost commit: recalculation can roll this rebuild back,
        # and a subscriber must not see a rebuild that did not stick.
        ActiveRecord.after_all_transactions_commit { publish_event('order.updated') }
      end
    end

    # Re-quotes every fulfillment for the given audience.
    #
    # @param audience [Symbol] {Spree::DeliveryMethod::STOREFRONT} (default)
    #   or {Spree::DeliveryMethod::BACKOFFICE}
    # @return [Array<Array<Spree::DeliveryRate>>]
    def refresh_delivery_rates(audience = DeliveryMethod::STOREFRONT)
      fulfillments.map { |fulfillment| fulfillment.refresh_rates(audience) }
    end

    # @deprecated Use {#refresh_delivery_rates}; removed in 6.3.
    def refresh_shipment_rates(audience = DeliveryMethod::STOREFRONT)
      Spree::Deprecation.warn(
        'Spree::Order#refresh_shipment_rates is deprecated and will be removed in Spree 6.3. Use #refresh_delivery_rates instead.'
      )
      refresh_delivery_rates(audience)
    end

    def set_fulfillments_cost
      fulfillments.each(&:update_amounts)
      recalculate_totals!
    end

    def shipping_method
      Spree::Deprecation.warn('Spree::Order#shipping_method is deprecated and will be removed in Spree 6.3. Please use Spree::Order#delivery_method')
      delivery_method
    end

    # Returns first available delivery method from the fulfillments
    # Useful for analytics and CSV exports
    # @return [Spree::DeliveryMethod]
    def delivery_method
      # This query will select the first available delivery method from the fulfillments.
      # It will use subquery to first select the delivery method id from the fulfillments' selected_delivery_rate.
      Spree::DeliveryMethod.
        where(id: fulfillments.with_selected_delivery_method.limit(1).pluck(:delivery_method_id)).
        limit(1).
        first
    end

    def is_risky?
      !payments.risky.empty?
    end

    # Cancels the order and records the canceler.
    # Delegates to {Spree::Orders::Cancel} workflow.
    #
    # @deprecated Call {Spree.order_cancel_workflow} directly — it exposes the
    #   full cancellation vocabulary (reason, note, refund_payments,
    #   notify_customer) this wrapper cannot pass through.
    # @param user [Spree.customer_class, nil] the user who canceled the order
    # @param canceled_at [Time, nil] the time of cancellation (defaults to current time)
    # @return [Spree::ServiceModule::Result]
    def canceled_by(user, canceled_at = nil)
      Spree::Deprecation.warn(
        'Spree::Order#canceled_by is deprecated and will be removed in Spree 6.3. Use Spree.order_cancel_workflow (Spree::Orders::Cancel) instead.'
      )
      Spree.order_cancel_workflow.call(order: self, canceler: user, canceled_at: canceled_at)
    end

    # Machine-free lifecycle: cancellation runs through the
    # {Spree::Orders::Cancel} workflow. There is no way back — a canceled
    # order stays canceled, as it does on every comparable platform.
    def cancel
      Spree.order_cancel_workflow.call(order: self).success?
    end

    def cancel!
      cancel || raise(ActiveRecord::RecordInvalid.new(self))
    end

    # Approves the order and records the approver.
    # Delegates to {Spree::Orders::Approve} service.
    #
    # @param actor [Object, nil] who approved it — an admin user or an API
    #   key (see Spree.actor_classes)
    # @return [Spree::ServiceModule::Result]
    def approved_by(actor = nil)
      Spree.order_approve_service.call(order: self, approver: actor)
    end

    def approved?
      !!approved_at
    end

    def can_approve?
      !approved?
    end


    def consider_risk
      considered_risky! if is_risky? && !approved?
    end

    def considered_risky!
      update_column(:considered_risky, true)

      # Manually publish update event since update_column bypasses callbacks
      publish_event('order.updated')
    end

    # Approves the order without recording an approver.
    # Delegates to {Spree::Orders::Approve} service.
    #
    # @return [Spree::ServiceModule::Result]
    def approve!
      Spree.order_approve_service.call(order: self)
    end

    def collect_backend_payment_methods
      store.payment_methods.active.select { |pm| pm.available_for_order?(self) }
    end


    # determines whether the inventory is fully discounted
    #
    # Returns
    # - true if inventory amount is the exact negative of inventory related adjustments
    # - false otherwise
    def fully_discounted?
      adjustment_total + line_items.map(&:final_amount).sum == 0.0
    end
    alias fully_discounted fully_discounted?

    def promo_code
      Spree::CouponCode.find_by(order: self, promotion: promotions).try(:code) || promotions.pluck(:code).compact.first
    end

    # Returns the valid promotions for the order
    # @return [Array<Spree::OrderPromotion>]
    def valid_promotions
      order_promotions.includes(:promotion).where(promotion_id: valid_promotion_ids).uniq(&:promotion_id)
    end

    # Returns the IDs of the valid promotions for the order
    # @return [Array<Integer>]
    def valid_promotion_ids
      discounts.promotion.nonzero.where.not(promotion_id: nil).distinct.pluck(:promotion_id)
    end

    # Returns the valid coupon promotions for the order
    # @return [Array<Spree::Promotion>]
    def valid_coupon_promotions
      promotions.
        where(id: valid_promotion_ids).
        coupons
    end

    # Returns item and whole order discount amount for Order
    # without fulfillment discounts (eg. Free Shipping)
    # @return [BigDecimal]
    def cart_promo_total
      Spree::Deprecation.warn(
        'Spree::Order#cart_promo_total is deprecated and will be removed in Spree 6.3. Please use order.cart.discount_total instead'
      )
      discounts.promotion.nonzero.for_line_items.sum(:amount)
    end

    def has_free_shipping?
      discounts.promotion.for_fulfillments.exists?
    end

    # @param omit_headers [Array<String>] columns to leave out, named by their
    #   header. A seller's export drops the buyer's email this way — see
    #   Spree::Exports::Orders.
    # @param custom_field_definitions [Array<Spree::CustomFieldDefinition>, nil]
    #   the export's custom field columns; every definition of the store when nil
    def to_csv(store = nil, omit_headers: [], custom_field_definitions: nil)
      store ||= self.store
      # Through the shared helper so the value row is built from exactly the
      # definitions, in exactly the order, that Export#custom_fields_headers
      # used for the header row — a mismatch shifts every value column.
      custom_field_values = custom_fields_for_csv(self, store, custom_field_definitions)

      csv_lines = []
      line_items.each_with_index do |line_item, index|
        csv_lines << Spree::CSV::OrderLineItemPresenter.new(
          self, line_item, index, custom_field_values, omit_headers: omit_headers
        ).call
      end
      csv_lines
    end

    private

    # An order placed in a split checkout owns no payments, so its money is
    # the sum of its shares of the group's instead — the same source
    # {Spree::Orders::UpdateStatuses} derives payment_status from.
    #
    # @return [Arel::Nodes::NamedFunction]
    def settled_payments_arel
      return super unless grouped?

      splits = Spree::PaymentSplit.arel_table
      net = splits.project(splits[:captured_amount].sum - splits[:refunded_amount].sum).
            where(splits[:order_id].eq(id))

      Arel::Nodes::NamedFunction.new('COALESCE', [Arel::Nodes::Grouping.new(net), Arel.sql('0')])
    end

    def ensure_can_be_deleted
      return true if can_be_deleted?

      errors.add(:base, :order_cannot_be_deleted, message: I18n.t('spree.order_cannot_be_deleted'))
      throw :abort
    end

    def valid_order_routing_strategy_class(klass_name)
      return if klass_name.blank?

      klass = Spree::ApiTyped.registered_class(Spree.order_routing.strategies, klass_name)
      return klass if klass

      Rails.logger.warn(
        "[Spree] Ignoring unregistered order routing strategy #{klass_name.inspect} " \
        "for order #{number.inspect}; falling back to the default strategy."
      )
      nil
    end

    def link_by_email
      self.email = customer.email if customer
    end

    # @deprecated Use {#email_required?} instead.
    def require_email
      Spree::Deprecation.warn(
        'Spree::Order#require_email is deprecated and will be removed in Spree 6.4. Use Spree::Order#email_required? instead.'
      )
      email_required?
    end

    def ensure_line_items_present
      unless line_items.present?
        errors.add(:base, :there_are_no_items_for_this_order, message: I18n.t('spree.there_are_no_items_for_this_order')) && (return false)
      end
    end

    def ensure_available_delivery_rates
      # Captured before destroy_all — afterwards there are no fulfillments
      # left to derive the undeliverable items from.
      undeliverable_line_items = line_items_without_delivery_rates

      if fulfillments.empty? || undeliverable_line_items.present?
        # After this point, order redirects back to 'address' state and asks user to pick a proper address
        # Therefore, shipments are not necessary at this point.
        fulfillments.destroy_all

        if undeliverable_line_items.present?
          product_names = undeliverable_line_items.map(&:name).to_sentence
          errors.add(:base, :products_cannot_be_shipped, product_names: product_names,
                     message: I18n.t('spree.products_cannot_be_shipped', product_names: product_names))
          self.warnings |= undeliverable_line_items.map do |line_item|
            {
              code: 'delivery_unavailable',
              message: I18n.t('spree.cart_line_item.delivery_unavailable', li_name: line_item.name),
              line_item_id: line_item.prefixed_id,
              variant_id: line_item.variant&.prefixed_id
            }.compact
          end
        else
          errors.add(:base, :items_cannot_be_shipped, message: I18n.t('spree.items_cannot_be_shipped'))
          self.warnings |= [{ code: 'delivery_unavailable', message: I18n.t('spree.items_cannot_be_shipped') }]
        end

        false
      end
    end

    def credit_card_nil_payment?(attributes)
      payments.store_credits.present? && Spree::Money::Rounding.blank_or_zero?(attributes[:amount])
    end
  end
end
