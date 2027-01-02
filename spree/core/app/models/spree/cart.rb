module Spree
  # The pre-completion (shopping + checkout) phase of a purchase. Completing
  # checkout copies a cart into an immutable {Spree::Order}; the cart is
  # retained with +completed_at+ set. Carts have no status column —
  # +completed_at+ is the only lifecycle marker.
  class Cart < Spree.base_class
    has_prefix_id :cart

    # cart.created / cart.updated / cart.deleted — the abandonment-tooling
    # signal (parity with 5.x, where incomplete orders emitted order.*).
    # Payload serializes through the V3 cart serializer by convention.
    publishes_lifecycle_events

    has_secure_token

    extend Spree::DisplayMoney

    include Spree::SingleStoreResource
    include Spree::Searchable
    include Spree::Purchase::Channel
    include Spree::Purchase::Company
    include Spree::Purchase::Freight
    include Spree::Purchase::QuantityRules
    include Spree::Purchase::PurchaseOrder
    include Spree::Purchase::Agent
    include Spree::Purchase::Market
    # A deleted market reads as none, so ensure_market_presence resolves a live one.
    belongs_to :market, class_name: 'Spree::Market'
    include Spree::Purchase::Currency
    include Spree::Purchase::Locale
    include Spree::Purchase::CheckoutSteps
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
    include Spree::HasCustomFields

    # A cart holds its order's custom fields until checkout completes, so a
    # merchant defines a field once, for orders. No definition is ever created
    # for a cart.
    def self.custom_field_definition_resource_type
      'Spree::Order'
    end

    def self.ensure_custom_field_definition_exists!(key_with_namespace, **)
      raise ArgumentError, "A cart cannot create custom field definitions: define #{key_with_namespace.inspect} for orders instead"
    end

    # @param key [String] a line item field's `namespace.key`
    # @return [String, nil] its label, for an error on a line the request wrote
    def storefront_line_item_custom_field_label(key)
      return if store.nil?

      namespace, field_key = self.class.extract_namespace_and_key(key)
      store.line_item_custom_field_definitions.find_by(namespace: namespace, key: field_key)&.label
    end

    # Concurrency is manual (the API's OrderLock semantics — compare
    # client-sent version, 409 on mismatch); Rails auto-locking must not
    # raise on internal saves.
    self.lock_optimistically = false

    # Single consolidated metadata JSON column (docs/plans/decisions.md
    # 2026-03-16 "Consolidate metadata").
    attribute :metadata, default: -> { {} }
    attribute :accept_marketing, :boolean, default: false

    money_methods :item_total, :adjustment_total, :included_tax_total, :additional_tax_total,
                  :discount_total, :fee_total, :delivery_total, :total, :payment_total, :outstanding_balance,
                  :tax_total, :pre_tax_item_amount, :pre_tax_total, :amount_due

    belongs_to :customer, class_name: "::#{Spree.customer_class}", optional: true
    # Codes are stored stripped + lowercased so lookups stay case-insensitive;
    # normalizes also applies to finder values.
    normalizes :coupon_code, with: ->(code) { code.to_s.strip.downcase.presence }

    # Pickup location choice, copied to the order at completion. Prefixed-ID
    # resolution and the pickup-enabled rule live in Spree::Carts::Update,
    # matching the Orders::Create twin.
    belongs_to :preferred_stock_location, class_name: 'Spree::StockLocation', optional: true

    has_many :line_items, -> { order(:created_at) }, class_name: 'Spree::LineItem', inverse_of: :cart, dependent: :destroy
    has_many :variants, through: :line_items
    has_many :products, through: :variants
    has_many :tax_lines, class_name: 'Spree::TaxLine', dependent: :destroy, inverse_of: :cart
    has_one :tax_identifier, class_name: 'Spree::TaxIdentifier', as: :owner,
                             dependent: :destroy, inverse_of: :owner
    has_many :discounts, class_name: 'Spree::Discount', dependent: :destroy, inverse_of: :cart
    has_many :fees, class_name: 'Spree::Fee', dependent: :destroy, inverse_of: :cart
    has_many :fulfillments, -> { order(:created_at, :id) }, class_name: 'Spree::Fulfillment', dependent: :destroy, inverse_of: :cart do
      def states
        pluck(:status).uniq
      end
    end
    has_many :fulfillment_items, through: :fulfillments, class_name: 'Spree::FulfillmentItem'
    # Legacy name (5.x carts were orders) — removed in 6.3
    has_many :shipments, -> { order(:created_at, :id) }, class_name: 'Spree::Fulfillment', inverse_of: :cart, deprecated: true
    has_many :order_promotions, class_name: 'Spree::OrderPromotion', inverse_of: :cart, dependent: :destroy
    has_many :promotions, through: :order_promotions, class_name: 'Spree::Promotion'
    has_many :payments, class_name: 'Spree::Payment', inverse_of: :cart, dependent: :destroy
    has_many :payment_sessions, class_name: 'Spree::PaymentSession', inverse_of: :cart, dependent: :destroy
    has_many :stock_reservations, class_name: 'Spree::StockReservation', inverse_of: :cart, dependent: :destroy
    has_one :order, class_name: 'Spree::Order', inverse_of: :cart
    # A cart spanning more than one seller completes into a group of orders
    # instead of a single one — exactly one of these two is ever set.
    has_one :order_group, class_name: 'Spree::OrderGroup', inverse_of: :cart

    alias items line_items

    scope :complete, -> { where.not(completed_at: nil) }
    scope :incomplete, -> { where(completed_at: nil) }

    # What a cart that never completed reads as (see #cart_status).
    OPEN_STATUSES = %w[active abandoned].freeze

    # Open carts untouched for longer than the store's abandoned-cart window:
    # the carts the reports count as abandoned for a period ending now.
    scope :abandoned, -> { incomplete.where(updated_at: ...Spree::Current.abandoned_cart_cutoff) }
    scope :with_status, lambda { |*statuses|
      wanted = statuses.flatten.map(&:to_s) & OPEN_STATUSES
      next none if wanted.empty?
      next incomplete if wanted.size == OPEN_STATUSES.size

      wanted == %w[abandoned] ? abandoned : incomplete.where(updated_at: Spree::Current.abandoned_cart_cutoff..)
    }
    # Carts someone can be reached about: the buyer gave an email, or is a
    # signed-in customer, whose cart carries no email of its own until checkout.
    # Two-state scope: see Spree::Base.ransack_flag for why the cast is done
    # inside the scope.
    scope :contactable, lambda { |*values|
      case Spree::Base.ransack_flag(*values)
      when true then where.not(email: [nil, '']).or(where.not(customer_id: nil))
      when false then where(email: [nil, ''], customer_id: nil)
      else all
      end
    }

    # Shape only — email presence during checkout is a Checkout::Requirements
    # concern, never a model validation (guest carts have no email).
    validates :email, length: { maximum: 254 }, email: true, allow_blank: true, if: :will_save_change_to_email?

    # The draft order list's filters, through the associations orders open:
    # the billing name and the items' SKU and seller.
    self.whitelisted_ransackable_attributes = %w[email created_at updated_at total total_quantity customer_id channel_id
                                                 market_id po_number currency locale agent_user_agent]
    self.whitelisted_ransackable_associations = %w[bill_address line_items]
    self.whitelisted_ransackable_scopes = %w[with_status contactable search]
    self.ransackable_scope_types = { 'with_status' => { 'list' => 'text' }, 'contactable' => 'boolean' }
    self.private_ransackable_attributes = {
      store: %w[total total_quantity customer_id channel_id market_id po_number currency locale agent_user_agent]
    }
    self.private_ransackable_scopes = { store: %w[with_status contactable search] }

    def self.ransackable_scopes_skip_sanitize_args
      super | %w[contactable]
    end

    # Carts whose own email, or whose customer's, matches.
    def self.search(query)
      # Ransack passes `true` when the scope is called as a bare flag (`q[search]=1`)
      return none unless query.is_a?(String) && query.present?

      customers = Spree.customer_class
      matches = where(search_condition(self, :email, query)).
                or(where(customer_id: customers.where(search_condition(customers, :email, query)).select(:id)))
      id = reference_id(query)
      id ? matches.or(where(id: id)) : matches
    end

    # The record id a cart's reference names: its prefixed id, or the part
    # after `cart_` the dashboard shows. Case-sensitive, as the id is.
    #
    # @param query [String]
    # @return [Integer, nil]
    def self.reference_id(query)
      reference = query.strip.delete_prefix("#{_prefix_id_prefix}_")
      return unless reference.match?(/\A[a-zA-Z0-9]{10,}\z/)

      id = Spree::PrefixedId.decode_prefixed_id("#{_prefix_id_prefix}_#{reference}")
      # Decoding is lenient, so a reference with a character added can name
      # the same id. Only the id's own reference counts.
      id if id && Spree::PrefixedId::SQIDS.encode([id]) == reference
    end
    private_class_method :reference_id

    # A shopper's own carts list also filters on the token and on completion.
    # The back office may not: the token is a guest cart's bearer credential,
    # which a prefix predicate would read out a character at a time, and it
    # lists open carts only.
    def self.ransackable_attributes(auth_object = nil)
      storefront = auth_object.respond_to?(:to_sym) && auth_object.to_sym == :store
      storefront ? super | %w[completed_at token] : super
    end

    before_update :ensure_updated_fulfillments, :homogenize_line_item_currencies, if: :currency_changed?
    # A session opened in the old currency would otherwise stay payable.
    # Noted on save: a later save in the same transaction resets saved changes.
    after_update -> { @currency_changed_since_commit = true }, if: :saved_change_to_currency?
    after_update_commit :cancel_payment_sessions_in_other_currencies, if: -> { @currency_changed_since_commit }

    delegate :name, to: :customer, prefix: true, allow_nil: true

    # @deprecated Store API bridge — carts have no order-style number; the
    #   prefixed ID is the identifier. Removed from the API in 6.5.
    # @return [String]
    def number
      prefixed_id
    end

    # Billed or shipped name, matching {Spree::Order#name}.
    #
    # @return [String, nil]
    def name
      if (address = bill_address || ship_address)
        address.full_name
      end
    end

    # The buyer's email: the one given at checkout, or the signed-in customer's.
    #
    # @return [String, nil]
    def contact_email
      email.presence || customer&.email
    end

    # @return [String, nil] the name on the cart's address, or the signed-in customer's
    def contact_name
      name.presence || customer&.full_name.presence
    end

    # Whether the cart has gone quiet for longer than the store's
    # abandoned-cart window, by the rule the reports count with.
    #
    # @return [String, nil] `active` or `abandoned`; nil once the cart has completed
    def cart_status
      return if completed_at?

      updated_at < Spree::Current.abandoned_cart_cutoff ? 'abandoned' : 'active'
    end

    # @param store [Spree::Store] whose time zone the times are written in
    # @return [Array<String, nil>] one row of the carts export
    def to_csv(store = nil)
      Spree::CSV::CartPresenter.new(self, store || self.store).call
    end

    # Replaces the token, revoking whoever held the old one. The first
    # rotation of a cart an agent created records that the buyer took it
    # over. A completion interrupted after its draft order was created leaves
    # that order (and a multi-seller group with its orders) holding the old
    # token, which is what the orders lookup matches on, so the purchase
    # moves with the cart.
    #
    # @return [String] the new token
    def rotate_token!
      old_token = token
      self.token = self.class.generate_unique_secure_token
      self.agent_handed_off_at ||= Time.current if agent?
      save!(validate: false)

      moved = { token: token, agent_handed_off_at: agent_handed_off_at, updated_at: Time.current }
      orders = Spree::Order.where(cart_id: id)
      orders = orders.or(Spree::Order.where(order_group_id: order_group.id)) if order_group
      orders.where(token: old_token).update_all(moved)
      order_group.update_columns(moved.slice(:token, :updated_at)) if order_group&.token == old_token

      token
    end

    # Enters a discount code. A code that applies, or is real but waits for
    # the cart to qualify, is kept: recalculation activates it later. Any
    # other code is never kept.
    #
    # @param code [String]
    # @return [Spree::PromotionHandler::Coupon] the handler, for its status
    def apply_discount_code(code)
      self.coupon_code = code
      handler = Spree.coupon_handler.new(self, enable_gift_cards: false).apply

      if handler.successful? || handler.status_code == :coupon_code_not_eligible
        save!(validate: false) if changed?
      elsif self[:coupon_code].present?
        update_column(:coupon_code, nil)
      end

      handler
    end

    # A completed cart is an immutable audit record — post-checkout life
    # belongs to the order. Blocks save/update_columns/touch/destroy at the
    # model level; the completion write itself passes because it fires while
    # the persisted completed_at is still nil.
    def readonly?
      super || (completed_at.present? && !completed_at_changed?)
    end

    # How long a completion attempt may hold the cart before its claim goes
    # stale — a crashed completion must not brick its cart.
    COMPLETING_CLAIM_TTL = 5.minutes

    # @return [Boolean] whether a completion attempt currently holds this cart
    def completing?
      completing_at.present?
    end

    # Whether this cart's contents and totals are fixed — mutations must wait
    # until the purchase completes. True while a completion attempt holds the
    # cart (see +completion_attempt_claimed?+), and while a gateway has
    # accepted money for it through a payment session (see
    # +payment_session_settled?+).
    #
    # @return [Boolean]
    def completion_claimed?
      completion_attempt_claimed? || payment_session_settled?
    end

    # Whether a live completion attempt holds this cart — its totals are fixed
    # and money may be moving, so mutations must wait until it finishes or the
    # claim goes stale. A payment-covered draft or a divided checkout resumes
    # its existing result instead of editing the cart that supplied it.
    #
    # Completion itself checks only this, not +completion_claimed?+: a cart
    # whose payment session settled must still be completable — by the
    # storefront's complete call or the gateway webhook — or the buyer is
    # charged without an order.
    #
    # @return [Boolean]
    def completion_attempt_claimed?
      return false if completing_at.blank?
      return true if completing_at > COMPLETING_CLAIM_TTL.ago || order_group.present?
      return false if order.nil?

      order.payments.valid.where(status: %w[pending processing completed]).sum(:amount) >= order.amount_due_at_checkout
    end

    # Whether a gateway has accepted money for this cart through a payment
    # session that has not been placed yet: a session the gateway reported
    # as accepted (processing or completed), or a live payment settled from
    # one. Completing the cart — through the storefront or the gateway's
    # webhook — places the order for exactly that money, so the cart must
    # keep the contents and totals it was charged for. An emptied or edited
    # cart can no longer complete, and the buyer stays charged without an
    # order.
    #
    # Released when the money is no longer held: the payment recorded for an
    # accepted session is voided or fails (an accepted session with no
    # payment row holds the cart until it completes), and no valid payment
    # past +checkout+ from any session remains — a failed, canceled or
    # expired session does not release the cart while one does. A session
    # still pending fences nothing. Nothing releases it on a timer: a
    # settled cart that cannot complete is released when its payment is
    # returned (see Spree::PaymentSessions::ReturnPayment), which invalidates
    # a refunded payment at once and voids an authorised one, because
    # unfencing it earlier would let the buyer change what they were charged
    # for.
    #
    # A session and a payment belong together when the payment's
    # +response_code+ is the session's +external_id+ under the same payment
    # method: identifiers are only unique per payment method, so a void
    # payment under another method must not release a session's claim.
    #
    # @return [Boolean]
    def payment_session_settled?
      return false unless persisted?

      # Queried rather than read from loaded associations: callers decide on
      # it under the cart's lock, where another request may just have paid.
      # Only the columns, so a session left by an uninstalled provider, whose
      # class no longer loads, cannot break the cart.
      accepted_money?(payment_sessions.scope.pluck(:status, :external_id, :payment_method_id),
                      payments.scope.pluck(:status, :response_code, :payment_method_id))
    end

    # The tax number recorded on the payment session whose money this cart
    # holds, the latest when there are several.
    #
    # @return [Hash, nil] without a +value+ when it was paid without a number, nil when
    #   nothing was paid or nobody recorded it
    def tax_identifier_snapshot_at_payment
      return unless persisted?

      recorded = payment_sessions.scope.where.not(tax_identifier_snapshot: nil).order(id: :desc).
                 pluck(:status, :external_id, :payment_method_id, :tax_identifier_snapshot)
      return if recorded.empty?

      paid = payments.scope.pluck(:status, :response_code, :payment_method_id)
      recorded.find { |*session, _snapshot| accepted_money?([session], paid) }&.last
    end

    # The same answer from the loaded payments and sessions, for showing it:
    # a list of carts then reads them once for the whole list.
    #
    # @return [Boolean]
    def payment_in_progress?
      accepted_money?(payment_sessions.map { |session| [session.status, session.external_id, session.payment_method_id] },
                      payments.map { |payment| [payment.status, payment.response_code, payment.payment_method_id] })
    rescue ActiveRecord::SubclassNotFound
      payment_session_settled?
    end

    # Sessions whose payment still holds money on this cart: recorded, past
    # +checkout+, and neither returned, voided nor failed. Chosen by that
    # payment rather than by session status, as +payment_session_settled?+
    # fences the cart: a failed, canceled or expired session can still have
    # been paid.
    #
    # @return [Array<Spree::PaymentSession>]
    def payment_sessions_holding_money
      payment_sessions.select do |payment_session|
        payment = payment_session.own_payment
        payment.present? && !payment.has_invalid_status? && !payment.checkout?
      end
    end

    # Whether a payment session on this cart may be taking money right now:
    # one the gateway is still collecting (+pending+ and not yet expired), or
    # one whose money the cart still holds (see +payment_session_settled?+).
    # A failed, canceled or expired session is not, so an abandoned payment
    # does not freeze the cart, and neither does an accepted one whose
    # payment was voided.
    #
    # @return [Boolean]
    def payment_session_in_flight?
      return false unless persisted?

      payment_sessions.not_expired.exists?(status: 'pending') ||
        payment_session_settled?
    end

    # Whether a payment session on this cart may still take money, or
    # already has: any session not canceled or expired. The gateway can
    # capture a session while it is still +pending+ here, before its webhook
    # lands, so only a retired session is safe to discard with the cart.
    #
    # Narrower in effect than +completion_claimed?+ on purpose: a pending
    # session does not fix the cart's contents, but destroying the cart
    # would take the session with it and leave the webhook nothing to
    # settle (see Spree::Carts::Merge).
    #
    # @return [Boolean]
    def payment_session_open?
      return false unless persisted?

      payment_sessions.where.not(status: Spree::PaymentSession::RETIRED_STATUSES).exists?
    end

    # Recomputes and persists money totals (item, tax, promotion, delivery)
    # and derived item counts. Convenience for
    # {Spree::Carts::RecalculateTotals}.
    def recalculate_totals!
      Spree.cart_recalculate_totals_workflow.call(cart: self)
    end

    def outstanding_balance
      total - payment_total
    end

    # Idempotent delivery-proposal rebuild — replaces the destructive
    # order-side create_proposed_fulfillments. Open fulfillments are rebuilt from
    # the current items/address; nothing here touches a completed cart. Until
    # deliveries can be proposed the cart gets none: preselecting the pickup
    # rate that is all a destination-less quote finds would choose pickup for
    # a customer who had not been offered anything.
    #
    # @param keep_selection [Boolean] false when the destination changed: a
    #   choice made for one address is not a choice for another
    def rebuild_fulfillments!(keep_selection: true)
      return if completed?

      previous_selections = keep_selection ? fulfillments.selected_rates_by_stock_location : {}
      pickup_points = keep_selection ? chosen_pickup_points : {}

      discounts.for_fulfillments.delete_all
      tax_lines.for_fulfillments.delete_all
      fees.for_fulfillments.delete_all

      fulfillment_ids = fulfillments.map(&:id)
      DeliveryRate.where(fulfillment_id: fulfillment_ids).delete_all
      Spree::ExternalReference.where(resource_type: Spree::Fulfillment.name, resource_id: fulfillment_ids).delete_all if fulfillment_ids.any?
      fulfillments.delete_all
      fulfillment_items.reset
      return fulfillments.reload unless can_propose_deliveries?

      # Appended rather than assigned: setting `cart` on each proposal already
      # files it under this cart's `fulfillments` (the association is
      # inverse_of it), so a collection assignment sees the rows as already
      # present, writes none of them, and the cart ends up with no proposals at
      # all.
      Spree::Stock::Coordinator.new(self).fulfillments.each do |fulfillment|
        fulfillment.address_id = ship_address_id
        fulfillment.order = nil
        fulfillment.carry_over_selection(previous_selections.fetch(fulfillment.stock_location_id, []))
        fulfillments << fulfillment
      end
      prune_undeliverable_fulfillments!
      restore_pickup_points(pickup_points)
      fulfillments.reload
    end

    # Whether a delivery method of this store changed after the cart's
    # delivery options were quoted — shown again, hidden, repriced or
    # deleted — so the options may no longer be the ones the store offers.
    # Nothing else invalidates them: they are otherwise rebuilt only when the
    # items or the destination change.
    #
    # @return [Boolean]
    def delivery_rates_stale?
      return false if completed?
      # The buyer may already be paying the quoted total at the gateway; a
      # new quote would leave that money short of the cart and stop it
      # completing. The quote stands until the session ends.
      return false if payment_session_in_flight?

      # Rates are written when a quote is made, so the oldest one dates it.
      quoted_at = Spree::DeliveryRate.where(fulfillment_id: Spree::Fulfillment.where(cart_id: id).select(:id)).
                  select(Spree::DeliveryRate.arel_table[:created_at].minimum)
      updated_at = Spree::DeliveryMethod.arel_table[:updated_at]

      # A timestamp ahead of this clock (another server's skew, an import)
      # would otherwise stay newer than every quote and re-quote on every read.
      Spree::DeliveryMethod.with_deleted.
        where(store_id: store_id).
        where(updated_at.gt(quoted_at.arel)).
        where(updated_at.lteq(Time.current)).
        exists?
    end

    # Quotes the delivery options again when {#delivery_rates_stale?}. The
    # customer's choice is kept while its method is still offered; otherwise
    # the default rate takes its place and the totals follow. A choice, a
    # price or a total that moved is recorded in +warnings+, so nobody pays a
    # total the customer has not seen. Callers hold the cart's lock.
    #
    # @return [Boolean] whether the options were quoted again
    def refresh_stale_delivery_rates!
      return false unless delivery_rates_stale?

      quoted = [total, chosen_deliveries]

      rebuild_fulfillments!
      recalculate_totals!
      return true if [total, chosen_deliveries] == quoted

      self.warnings |= [{ code: 'delivery_option_changed', message: I18n.t('spree.delivery_option_changed') }]
      true
    end

    # What the customer chose for delivery and what it costs them: per origin,
    # since each ships its own parcel, and with the service, since a carrier
    # method quotes one rate per service.
    #
    # @return [Array<Array>] the origin, delivery method, carrier, service and cost of each selected rate
    def chosen_deliveries
      Spree::DeliveryRate.joins(:fulfillment).
        where(Spree::Fulfillment.table_name => { cart_id: id }, selected: true).
        pluck(Spree::Fulfillment.arel_table[:stock_location_id], :delivery_method_id, :carrier, :service_level, :cost).
        sort_by { |row| row.map(&:to_s) }
    end

    # Drops proposals that found no delivery rates and surfaces a
    # delivery_unavailable warning per affected line item (parity with the
    # order-side ensure_available_delivery_rates).
    def prune_undeliverable_fulfillments!
      candidates = fulfillments.reload.to_a
      ActiveRecord::Associations::Preloader.new(records: candidates, associations: :delivery_rates).call
      undeliverable = candidates.select { |fulfillment| fulfillment.delivery_rates.empty? }
      return if undeliverable.empty?

      affected_line_items = undeliverable.flat_map(&:line_items).uniq
      ActiveRecord::Associations::Preloader.new(records: affected_line_items, associations: { variant: :product }).call
      undeliverable.each(&:destroy)
      self.warnings |= affected_line_items.map do |line_item|
        {
          code: 'delivery_unavailable',
          message: I18n.t('spree.cart_line_item.delivery_unavailable', li_name: line_item.name),
          line_item_id: line_item.prefixed_id
        }
      end
    end

    def ensure_available_delivery_rates
      if fulfillments.empty? || fulfillments.any? { |fulfillment| fulfillment.delivery_rates.blank? }
        errors.add(:base, :items_cannot_be_shipped, message: I18n.t('spree.items_cannot_be_shipped'))
        return false
      end
      true
    end

    def set_fulfillments_cost
      fulfillments.each(&:update_amounts)
      self.delivery_total = fulfillments.reload.to_a.sum(&:cost)
      update_columns(
        delivery_total: delivery_total,
        total: item_total + delivery_total + adjustment_total,
        updated_at: Time.current
      )
    end

    def ensure_updated_fulfillments
      rebuild_fulfillments! unless completed?
    end

    # Re-prices, re-taxes and rebuilds delivery proposals — the
    # recalculation-on-write replacement for transition-triggered rebuilds.
    # Called by Carts::Update after address/market changes.
    #
    # @param keep_selection [Boolean] true when the parcel still goes where it
    #   did (a market change, a corrected phone number), so the chosen
    #   delivery is kept and quoted again
    def recalculate_for_address_change!(keep_selection: false)
      # One provider round for the whole cart, and persisted: a per-item loop
      # would ask an external pricing system once per line, and nothing here
      # saves the line items — rebuild_fulfillments! and recalculate_totals!
      # reset the association cache and would drop assigned-but-unsaved
      # figures.
      # A strict store would rather refuse than reprice on a figure it cannot
      # stand behind, so a pricing failure stops the recalculation instead of
      # carrying on with stale prices and a rebuilt delivery quote around them.
      result = Spree::Carts::PriceItems.new.call(cart: self, line_items: line_items.reload)
      raise Spree::Pricing::PriceResolution::ProviderUnavailable, result.error.to_s if result.failure?

      Spree::Carts::PriceItems.apply(result.value)
      rebuild_fulfillments!(keep_selection: keep_selection)
      recalculate_totals!
    end

    # Binds a signing-in customer to the cart through the swappable associate
    # service, the same one Order#associate_customer! calls.
    def associate_customer!(customer, override_email = true)
      Spree.cart_associate_service.call(guest_cart: self, customer: customer, override_email: override_email)
    end

    # Merges another cart into this one through the swappable merge workflow
    # (Spree::Dependencies.cart_merge_workflow).
    def merge!(other_cart, customer = nil)
      Spree.cart_merge_workflow.call(cart: self, other_cart: other_cart, customer: customer)
      reload
    end

    # The variants this cart's buyer may order: the channel's live
    # publications the cart's market may buy, narrowed to the catalogs the
    # cart's company, customer group or channel resolve to. Status, stock and
    # currency are left to the add and checkout checks, which explain a
    # refusal rather than reading as not found.
    #
    # @return [ActiveRecord::Relation<Spree::Variant>]
    def orderable_variants
      Spree::SalesContext.new(
        store: store, channel: channel, market: market, customer: customer, company: resolved_company, resolve_company: false
      ).orderable_variants
    end

    # Which of the cart's variants its buyer may order. Carts loaded as a list
    # are answered together, one read for all that share a buyer, company,
    # channel and market. Kept until the cart is reloaded.
    #
    # @return [Set<Integer>]
    def orderable_variant_ids
      buyer = buyer_key
      variant_ids = line_items.map(&:variant_id)
      return @orderability[:orderable] if @orderability && @orderability[:buyer] == buyer && @orderability[:checked].superset?(variant_ids.to_set)

      alike = listed_carts_of_same_buyer
      checked = alike.flat_map { |cart| cart.line_items.map(&:variant_id) }.to_set
      orderable = orderable_variants.where(id: checked.to_a).pluck(:id).to_set
      alike.each { |cart| cart.orderability = { buyer: buyer, checked: checked, orderable: orderable } }
      orderable
    end

    def reload(*)
      @orderability = nil
      super
    end

    # The carts this one was listed with that share its buyer, company, channel
    # and market, itself included: the ones a single catalog check can answer.
    #
    # @return [Array<Spree::Cart>]
    def listed_carts_of_same_buyer
      listed = lazy_preload_context&.records&.grep(Spree::Cart) || []
      [self] | listed.select { |cart| cart.buyer_key == buyer_key }
    end

    # Removes out-of-stock/discontinued items and populates warnings
    # (mirrors Order#remove_out_of_stock_items!).
    def remove_out_of_stock_items!
      existing_warnings = warnings
      result = Spree.cart_remove_out_of_stock_items_service.call(cart: self)
      return self unless result.success?

      cart, _messages, new_warnings = result.value
      cart.warnings = existing_warnings | (new_warnings || [])
      cart
    end

    # Whether this cart shows a batch coupon code it does not hold — used,
    # taken by another cart or order, or given up by one — and so can never
    # discount it.
    #
    # @return [Boolean]
    def coupon_code_unavailable?
      code = read_attribute(:coupon_code)
      return false if code.blank?

      record = Spree::CouponCode.where(promotion_id: store.promotions.select(:id)).find_by(code: code)
      record.present? && record.cart_id != id
    end

    # The discount codes this cart holds: the codes of its promotions, the
    # batch codes it claimed, and an entered code still waiting to qualify.
    #
    # @return [Array<String>] lowercased
    def discount_codes
      codes = promotions.where.not(code: [nil, '']).pluck(:code) +
              Spree::CouponCode.held_by(self).pluck(:code) +
              [self[:coupon_code]]
      codes.compact_blank.map(&:downcase).uniq
    end

    # Drops an entered batch coupon code this cart no longer holds, and warns
    # the shopper, who otherwise sees the discount vanish.
    #
    # @return [Spree::Cart]
    def remove_unavailable_coupon_code!
      return self unless coupon_code_unavailable?

      removed = with_lock do
        # Checked under the lock, as the completion claim itself is: a
        # completing cart's code sits on its draft order while the payment
        # runs, and a failed payment hands it back.
        next false if completion_claimed? || !coupon_code_unavailable?

        Spree.coupon_handler.new(self, enable_gift_cards: false).remove(read_attribute(:coupon_code))
        true
      end
      self.warnings |= [{ code: 'coupon_code_unavailable', message: I18n.t('spree.coupon_code_unavailable') }] if removed
      self
    end

    protected

    attr_writer :orderability

    # Everything {#orderable_variants} depends on. The named company, not the
    # resolved one: the same buyer naming the same company resolves alike, and
    # comparing a list of carts must not look up memberships.
    def buyer_key
      [store_id, channel_id, market_id, customer_id, company_id]
    end

    private

    def cancel_payment_sessions_in_other_currencies
      @currency_changed_since_commit = false
      return unless payment_sessions.unused.in_other_currency_than(currency).exists?

      Spree::Payments::CancelUnusedSessionsJob.perform_later(cart_id: id)
    end

    # @return [Hash{Array => Array<Hash, nil>}] each parcel's pickup point, nil
    #   for a parcel without one, by origin and delivery method
    def chosen_pickup_points
      parcels_by_delivery(fulfillments.includes(selected_delivery_rate: :delivery_method).order(:id)).
        transform_values { |parcels| parcels.map(&:pickup_point_data) }.
        select { |_delivery, points| points.any? }
    end

    # A pickup point the customer chose stays chosen while the re-quoted
    # fulfillment from the same origin still selects the same method. One
    # origin can ship several parcels: each keeps its own point, and when their
    # number changed the chosen points go to the first ones.
    def restore_pickup_points(pickup_points)
      return if pickup_points.empty?

      parcels_by_delivery(fulfillments.sort_by(&:id)).each do |delivery, parcels|
        points = pickup_points.fetch(delivery, [])
        points = points.compact if points.size != parcels.size
        parcels.zip(points) { |parcel, point| parcel.update_columns(pickup_point_data: point) if point }
      end
    end

    def parcels_by_delivery(parcels)
      parcels.group_by { |parcel| [parcel.stock_location_id, parcel.delivery_method&.id] }
    end

    # A missing required order field is a checkout requirement, so the
    # shopper can still clear a value while checking out.
    def enforce_required_storefront_custom_fields?
      false
    end

    # See +payment_session_settled?+.
    #
    # @param sessions [Array<Array>] each session's status, external id and payment method id
    # @param all_payments [Array<Array>] each payment's status, response code and payment method id
    def accepted_money?(sessions, all_payments)
      statuses = all_payments.select { |_, response_code, _| response_code.present? }.
                 group_by { |_, response_code, payment_method_id| [response_code, payment_method_id] }.
                 transform_values { |rows| rows.map(&:first) }

      sessions.any? do |status, external_id, payment_method_id|
        own = statuses.fetch([external_id, payment_method_id], [])
        live = own - Spree::Payment::INVALID_STATUSES

        # An accepted session holds the cart while it has no void or failed
        # payment, or while a payment settled from it is still valid.
        (status.in?(%w[processing completed]) && (live.any? || own.empty?)) || (live - ['checkout']).any?
      end
    end
  end
end
