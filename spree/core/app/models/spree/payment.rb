module Spree
  class Payment < Spree.base_class
    has_prefix_id :py  # Stripe: py_

    include Spree::DerivedNumber
    derives_number infix: 'P'
    include Spree::HasCustomFields
    include Spree::Metadata
    include Spree::CanonicalDecimals

    canonical_decimals :amount
    if defined?(Spree::Security::Payments)
      include Spree::Security::Payments
    end

    extend Spree::DisplayMoney

    include Spree::Payment::Processing
    include Spree::Payment::CustomEvents

    publishes_lifecycle_events
    publishes_events :captured, :completed, :paid, :refunded, :voided,
                     :capture_requested, :capture_failed, :void_requested, :void_failed

    # Codes follow ActiveMerchant's AVSResult. A part the issuer matched and a
    # part it did not check is not risky, either way round: `B` (street
    # matched, postal code not checked) and `P` (postal code matched, street
    # not checked). `P` is what a card form that collects only the postal
    # code gets back, so flagging it would warn on most card payments.
    NON_RISKY_AVS_CODES = %w[B D H J M P Q T V X Y].freeze
    RISKY_AVS_CODES     = %w[A C E F G I K L N O R S U W Z].freeze
    INVALID_STATUSES    = %w(failed invalid void).freeze
    INVALID_STATES      = INVALID_STATUSES
    deprecate_constant :INVALID_STATES

    GATEWAY_PROCESSING_ERRORS_METADATA_KEY = 'gateway_processing_errors'.freeze
    # Where Spree kept gateway errors before 6.1. Read only until the upgrade
    # step has moved them; removed in 6.4.
    LEGACY_GATEWAY_PROCESSING_ERRORS_CUSTOM_FIELD_KEY = 'gateway.processing_errors'.freeze

    # Statuses a payment can be voided / captured from, before the payment
    # method is consulted. Extend them to support gateways with other flows.
    VOIDABLE_STATUSES   = %w[pending processing completed checkout].freeze
    CAPTURABLE_STATUSES = %w[checkout pending].freeze
    AUTHORIZABLE_STATUSES = %w[checkout failed].freeze
    # A payment settlement must leave alone: captured, or waiting on its
    # provider's answer to a capture or void.
    SETTLED_OR_WAITING_STATUSES = %w[completed requested].freeze
    # Metadata key on a session payment Spree does not keep: its money goes
    # back to the buyer (see Spree::PaymentSessions::ReturnPayment).
    UNAPPLIED = 'spree_unapplied'.freeze
    # Metadata key settlement sets when the provider took the money in another
    # currency than the session asked for, so it is refunded by hand.
    PROVIDER_CURRENCY = 'spree_provider_currency'.freeze
    # Metadata key on a payment Spree does not keep but cannot refund itself:
    # staff refund it at the provider (see Spree::PaymentSessions::ReturnPayment).
    REFUND_BY_HAND = 'spree_refund_by_hand'.freeze
    # The provider's id for the charge or capture a payment session settled with.
    PROVIDER_REFERENCE = 'spree_provider_reference'.freeze
    # The provider's id for a capture taken later from the authorization
    # PROVIDER_REFERENCE names, so a decline of that capture fails the payment.
    PROVIDER_CAPTURE_REFERENCE = 'spree_provider_capture_reference'.freeze

    with_options inverse_of: :payments do
      belongs_to :order, class_name: 'Spree::Order', touch: true, optional: true
      belongs_to :cart, class_name: 'Spree::Cart', optional: true
      # A grouped checkout's payment belongs to the group: there is one charge
      # for the whole basket, and the per-order shares are payment_splits.
      belongs_to :order_group, class_name: 'Spree::OrderGroup', optional: true
      belongs_to :payment_method, -> { with_deleted }, class_name: 'Spree::PaymentMethod'
    end

    has_many :payment_splits, class_name: 'Spree::PaymentSplit', dependent: :destroy, inverse_of: :payment
    belongs_to :source, polymorphic: true, optional: true

    validate :exactly_one_owner

    has_many :offsets, -> { offset_payment }, class_name: 'Spree::Payment', foreign_key: :source_id
    has_many :capture_events, class_name: 'Spree::PaymentCaptureEvent'
    has_many :refunds, inverse_of: :payment

    has_one :payment_session, class_name: 'Spree::PaymentSession',
            foreign_key: :external_id,
            primary_key: :response_code

    validates :payment_method, presence: true
    validates :source, presence: true, if: :source_required?
    validates :response_code, uniqueness: { scope: [:order_id, :payment_method_id] }, allow_nil: true
    validate :payment_method_available_for_order, on: :create

    before_validation :validate_source

    after_initialize :set_amount, if: -> { new_record? && owner.present? && !amount_changed? }

    #
    # Callbacks
    before_create :assign_risk_codes_from_source
    # invalidate previously entered payments
    after_create :invalidate_old_payments
    after_create :create_eligible_credit_event
    # Every other change reaches the order through payment events, which the
    # order status subscriber answers. Destruction cannot: Payment is not
    # paranoid, so the row is gone by the time payment.deleted lands and its
    # payload carries no owner — nothing can lead the subscriber back to the
    # order, which still has to stop counting that money.
    after_destroy :recalculate_owner_totals

    attr_accessor :source_attributes, :request_env, :capture_on_dispatch
    attribute :skip_source_requirement, :boolean, default: false
    # Set when recording money a gateway already took: it is recorded even
    # beyond what the owner still owes, so that it can be returned.
    attribute :skip_amount_limit, :boolean, default: false

    after_initialize :build_source

    validates :amount, numericality: true
    # Set when the merchant charges a saved source with no buyer present, such
    # as a subscription renewal; sent to the gateway as the +initiator+ option.
    validates :initiator, inclusion: { in: %w[merchant] }, allow_nil: true
    validates :failure_kind, inclusion: { in: Spree::PaymentResponse::FAILURE_KINDS.map(&:to_s) }, allow_nil: true
    validate :amount_must_be_less_than_or_equal_to_max_amount, if: -> { !skip_amount_limit && (new_record? || amount_changed?) }

    delegate :store_credit?, to: :payment_method, allow_nil: true
    delegate :name,          to: :payment_method, allow_nil: true, prefix: true
    default_scope { order(:created_at) }

    scope :from_credit_card, -> { where(source_type: 'Spree::CreditCard') }
    # @deprecated use the status scopes / +where(status:)+ — removed in 6.3
    scope :with_state, ->(s) { where(status: s.to_s) }
    # "offset" is reserved by activerecord
    scope :offset_payment, -> { where("source_type = 'Spree::Payment' AND amount < 0 AND status = 'completed'") }

    # checkout/processing/pending/completed/failed/void scopes and predicates
    # come from has_status below.
    scope :incomplete, -> { where.not(status: 'completed') }

    scope :risky, -> { where("avs_response IN (?) OR (cvv_response_code IS NOT NULL and cvv_response_code != 'M') OR status = 'failed'", RISKY_AVS_CODES) }
    scope :valid, -> { where.not(status: INVALID_STATUSES) }

    scope :store_credits, -> { where(source_type: Spree::StoreCredit.to_s) }
    scope :not_store_credits, -> { where(arel_table[:source_type].not_eq(Spree::StoreCredit.to_s).or(arel_table[:source_type].eq(nil))) }

    self.whitelisted_ransackable_associations = %w[payment_method order source]
    ransack_alias :state, :status # @deprecated filter alias — removed in 6.5
    # `number` is deliberately absent: it is derived (its column is NULL on
    # 6.0 rows), so a filter on it silently matches nothing. The 6.1 payment
    # `reference` becomes the searchable identifier
    # (docs/plans/6.0-6.1-b2b-payment-terms.md).
    self.whitelisted_ransackable_attributes = %w[amount status state response_code avs_response cvv_response_code cvv_response_message
                                                 failure_kind]

    # transaction_id is much easier to understand
    alias_attribute :transaction_id, :response_code

    delegate :currency, :store, to: :owner

    money_methods :amount, :credit_allowed
    alias money display_amount # for compatibility with older versions of Spree

    # No state machine — transitions run inside Spree::Payments workflows and
    # Spree::Payment::Processing (docs/plans/6.0-service-workflows.md). The
    # `invalid` status deliberately generates no predicate or scope: `invalid?`
    # is ActiveModel's, use +has_invalid_status?+.
    include Spree::HasStatus
    # `requested` waits on the provider's webhook after it accepted a capture
    # or void (a gateway answering `requested?`). It is in none of the
    # claimable, voidable or capturable lists: nothing may start on the
    # payment until the provider answers.
    has_status :checkout, :processing, :pending, :requested, :completed, :failed, :void, :invalid,
               default: :checkout

    # Status writes, called from the payments workflows and Processing. The
    # completed/voided events publish here — the one place the status changes —
    # replacing the machine's after_transition callbacks.
    # failed is deliberately claimable: a failure can be transient — a
    # gateway outage, a network timeout, our own error — and the retry is
    # simply running the workflow again on the same row. The row must be
    # reused, not replaced: response_code is unique per order, so a session
    # payment's intent can only ever live on one payment.
    CLAIMABLE_STATUSES = %w[checkout pending processing failed].freeze

    # Atomically claims the payment for gateway processing. Only a live or
    # retryable payment can be claimed, so a stale instance can never
    # resurrect a payment another writer already settled and drive the
    # gateway again.
    #
    # @return [Boolean] false when the payment completed concurrently — the
    #   caller's outcome already exists and the claim must be a no-op
    # @raise [Spree::Core::GatewayError] for a dead payment (void, invalid)
    def started_processing!
      # A new attempt has not failed, whatever the last one's reason was.
      if new_record?
        self.status = 'processing'
        self.failure_kind = nil
        save!
        return true
      end

      claimed = self.class.where(id: id, status: CLAIMABLE_STATUSES).
                update_all(status: 'processing', failure_kind: nil, updated_at: Time.current) == 1
      if claimed
        self.status = 'processing'
        self.failure_kind = nil
        clear_attribute_changes(%w[status failure_kind])
        return true
      end

      fresh_status = self.class.where(id: id).pick(:status)
      return false if fresh_status == 'completed'

      raise Spree::Core::GatewayError, "Payment #{number} is #{fresh_status} and cannot be processed"
    end

    def pend!
      update!(status: 'pending')
    end

    def complete!
      update!(status: 'completed')
      publish_event('payment.completed')
      true
    end

    # The single void writer. A compare-and-swap rather than a plain save:
    # of two racing voids only the one whose update moves the row publishes
    # payment.voided, so the loser is an idempotent no-op. Callers that
    # already asked the gateway pass the authorization it returned.
    #
    # @param authorization [String, nil] written only when present — a
    #   successful void without one must not null the stored reference
    # @return [Boolean] false when the payment was already void
    def void!(authorization: nil)
      if new_record?
        self.status = 'void'
        self.response_code = authorization if authorization.present?
        save!
        publish_event('payment.voided')
        return true
      end

      updates = { status: 'void', updated_at: Time.current }
      updates[:response_code] = authorization if authorization.present?

      return false unless self.class.where(id: id).where.not(status: 'void').update_all(updates) == 1

      assign_attributes(updates.except(:updated_at))
      clear_attribute_changes(updates.except(:updated_at).keys)
      publish_event('payment.voided')
      true
    end

    # The provider accepted a void and answers by webhook, which voids the
    # payment then. A payment already void, or already waiting, is left as it
    # is: a second request's late answer must not reopen it.
    def request_void!
      updates = { status: 'requested', updated_at: Time.current }
      return false unless self.class.where(id: id).where.not(status: %w[void requested]).update_all(updates) == 1

      assign_attributes(updates.except(:updated_at))
      clear_attribute_changes(%i[status])
      publish_event('payment.void_requested')
      true
    end

    def failure!
      update!(status: 'failed')
    end
    alias failure failure!

    def invalidate!
      update!(status: 'invalid')
    end

    # Guards preserved from the machine's transition graph, consulted by the
    # workflows before money moves.
    def can_complete?
      status.in?(%w[processing pending checkout])
    end

    def can_pend?
      status.in?(%w[checkout processing])
    end

    # Whether the payment is in a status that can be voided and its payment
    # method agrees. A gateway that cannot void a capture returns false from
    # +can_void?(payment)+ for completed payments.
    def can_void?
      status.in?(VOIDABLE_STATUSES) &&
        (!payment_method.respond_to?(:can_void?) || payment_method.can_void?(self))
    end

    # Whether staff can ask the gateway to authorize the payment on its saved
    # source, with no buyer present: one never authorized (not charged yet, or
    # declined or unanswered), which no checkout session backs. The session is
    # asked last, as it costs a query.
    def can_authorize?
      status.in?(AUTHORIZABLE_STATUSES) && !capture_attempted? && payment_method.present? &&
        payment_method.source_required? && payment_method.unattended_payments_supported? &&
        source.present? && !source.try(:deleted?) && payment_session.nil?
    end

    # Whether the payment can be captured from the back office. A failed one
    # can, when its capture failed, or when it was never authorized and can be:
    # the capture authorizes it first.
    def can_capture?
      return capture_attempted? || can_authorize? if failed?

      status.in?(CAPTURABLE_STATUSES) &&
        (!payment_method.respond_to?(:can_capture?) || payment_method.can_capture?(self))
    end

    # Whether this payment is only a record of money that moved elsewhere, so
    # nothing done to it may reach a payment provider: a payment on the
    # Imported method, or one an import recorded without a provider reference.
    # A payment staff add to an imported order later is a real charge.
    def record_only?
      imported_method? || (response_code.blank? && order&.imported? && written_by_import?)
    end

    # The import dates its payment at the order's placement; anything added in
    # Spree since is newer. Within a second, because completed_at has no
    # fractional seconds on MySQL.
    def written_by_import?
      created_at.present? && order.completed_at.present? && created_at <= order.completed_at + 1.second
    end

    def imported_method?
      payment_method.is_a?(Spree::PaymentMethod::Imported)
    end

    # Whether a capture was ever asked of the gateway, which only an authorized
    # payment reaches. Read off the rows, so a list preloads them in one query.
    def capture_attempted?
      capture_events.to_a.any?
    end

    # What the provider is still answering for a `requested` payment: a capture
    # leaves a capture event waiting, a void leaves none.
    #
    # @return [String, nil] 'capture', 'void', or nil when nothing is requested
    def requested_action
      return unless requested?

      # Read off the loaded rows when a list preloaded them, so serializing one
      # costs no query per payment.
      waiting = capture_events.loaded? ? capture_events.any?(&:requested?) : capture_events.requested.exists?
      waiting ? 'capture' : 'void'
    end

    # The category of #failure_kind, which says what to do next.
    #
    # @return [String, nil] one of Spree::PaymentResponse::FAILURE_CATEGORIES, or nil when it did not fail
    def failure_category
      Spree::PaymentResponse.failure_category(failure_kind).to_s if failure_kind.present?
    end

    # Why this payment failed, as the Store API and webhooks report it. A
    # customer is told a suspected fraud was declined, since telling a card
    # tester a fraud check stopped them helps them.
    #
    # @param hide_fraud [Boolean] report fraud_suspected as declined
    # @return [String, nil] a failure category, or nil unless the payment is failed
    def reported_failure_category(hide_fraud: true)
      return unless failed?

      category = failure_category
      hide_fraud && category == 'fraud_suspected' ? 'declined' : category
    end

    # @deprecated read +status+ — removed in 6.3
    def state
      Spree::Deprecation.warn('Spree::Payment#state is deprecated and will be removed in Spree 6.3. Use #status instead.')
      status
    end

    # @deprecated write +status+ — removed in 6.3
    def state=(value)
      Spree::Deprecation.warn('Spree::Payment#state= is deprecated and will be removed in Spree 6.3. Use #status= instead.')
      self.status = value
    end

    def source
      return super if payment_method.nil?
      return super unless payment_method.source_required?

      payment_method.payment_source_class.unscoped { super }
    end

    def max_amount
      return amount if owner.nil?

      amount_from_order = owner.total - owner.payment_total
      # A payment Spree is returning pays for nothing, so the buyer can pay again.
      amount_from_order += owner.returning_payment_total if owner.respond_to?(:returning_payment_total)
      # A refund for returned goods settled what was owed for them; without
      # this the order would accept a fresh charge for goods it took back.
      amount_from_order -= owner.returned_items_refund_total if owner.respond_to?(:returned_items_refund_total)

      if payment_method&.store_credit?
        store_credits = owner.available_store_credits
        store_credits.any? ? [store_credits.first.amount_remaining, amount_from_order].min : amount_from_order
      else
        amount_from_order
      end
    end

    # Resizes a store credit payment that has not been taken yet. Completion
    # takes it against the eligibility event recorded for its amount, so the
    # new amount needs one of its own.
    #
    # @param new_amount [BigDecimal]
    # @return [void]
    def update_store_credit_amount!(new_amount)
      return if amount == new_amount

      update_column(:amount, new_amount)
      create_eligible_credit_event
    end

    # Statuses a payment can be resized from: nobody has claimed it for the
    # gateway yet, and it has not settled.
    RESIZABLE_STATUSES = %w[checkout pending failed].freeze

    # Shrinks this payment to +new_amount+ while nobody has claimed it. One
    # conditional UPDATE, so a payment another run is charging (processing)
    # or one that settled since the caller read it keeps the amount the
    # gateway sees. An unsaved payment is resized in memory and saved with
    # its claim. Store credit gets an eligibility event for the new amount,
    # as {#update_store_credit_amount!} records one.
    #
    # @param new_amount [BigDecimal]
    # @return [Boolean] false when the payment was claimed or completed meanwhile
    def resize_if_unclaimed!(new_amount)
      if new_record?
        self.amount = new_amount
        return true
      end

      resized = self.class.unscoped.where(id: id, status: RESIZABLE_STATUSES).
                update_all(amount: new_amount, updated_at: Time.current)
      return false if resized.zero?

      self.amount = new_amount
      clear_attribute_changes(%i[amount])
      create_eligible_credit_event if store_credit?
      true
    end

    # Voids this payment while nobody has claimed it. One conditional UPDATE,
    # so a payment another run is charging (processing) is not overwritten
    # and its capture can still be recorded. The caller publishes
    # payment.voided, outside any lock it holds.
    #
    # @return [Boolean] false when the payment was claimed or settled meanwhile
    def void_if_unclaimed!
      voided = self.class.unscoped.where(id: id, status: RESIZABLE_STATUSES).
               update_all(status: 'void', updated_at: Time.current)
      return false if voided.zero?

      self.status = 'void'
      clear_attribute_changes(%i[status])
      true
    end

    def offsets_total
      offsets.sum(:amount)
    end

    # A requested refund keeps its amount reserved until the provider answers.
    def credit_allowed
      amount - (offsets_total.abs + refunds.not_failed.sum(:amount))
    end

    def can_credit?
      credit_allowed > 0
    end

    # we shouldn't allow deleting payments via admin interface
    def can_be_deleted?
      false
    end

    # see https://github.com/spree/spree/issues/981
    def build_source
      return unless new_record?

      if source_attributes.present? && source.blank? && payment_method.try(:payment_source_class)
        self.source = if source_attributes[:id].present? && source_attributes[:id] != :new
                        payment_method.payment_source_class.find(source_attributes[:id])
                      else
                        payment_method.payment_source_class.new(source_attributes)
                      end

        if source.customer_id.present? && source.customer_id != owner&.customer_id
          self.source = nil
          return
        end

        source.payment_method_id = payment_method.id if source.respond_to?(:payment_method_id)
        source.customer_id = owner.customer_id if owner
      end
    end

    def actions
      return [] unless payment_source&.respond_to?(:actions)

      payment_source.actions.select { |action| !payment_source.respond_to?("can_#{action}?") || payment_source.send("can_#{action}?", self) }
    end

    def payment_source
      res = source.is_a?(Payment) ? source.source : source
      res || payment_method
    end

    def is_avs_risky?
      return false if avs_response.blank? || NON_RISKY_AVS_CODES.include?(avs_response)

      true
    end

    # Matches +Payment.risky+: any result other than a match counts, whatever
    # message the gateway sent with it.
    def is_cvv_risky?
      return false if cvv_response_code == 'M'
      return false if cvv_response_code.nil?

      true
    end

    # The payment's page in the provider's dashboard. Only https links are
    # returned, since staff open it from the admin and a gateway may build it
    # from values the provider sent back.
    #
    # @return [String, nil]
    def gateway_dashboard_payment_url
      url = payment_method.try(:gateway_dashboard_payment_url, self)
      return if url.blank?

      uri = URI.parse(url)
      url if uri.is_a?(URI::HTTPS) && uri.host.present?
    rescue URI::InvalidURIError
      nil
    end

    # Read off the rows when a list preloaded them.
    def captured_amount
      return capture_events.select { |event| event.status.in?([nil, 'completed']) }.sum(&:amount) if capture_events.loaded?

      capture_events.completed_or_unset.sum(:amount)
    end

    def uncaptured_amount
      amount - captured_amount
    end

    # What the order still owes besides this payment: its total less what its
    # other payments captured and, with +including_in_flight+, what they hold
    # authorized. An order can carry several live payments, so this is the
    # most any one of them may take. Read from the payment rows rather than
    # the order's cached totals, which trail the payments settling.
    #
    # @param including_in_flight [Boolean] also count other pending and
    #   processing payments
    # @param including_processing [Boolean] also count other processing
    #   payments — the ones being charged at the gateway right now
    # @return [BigDecimal, nil] nil for a payment not made against an order
    def amount_owed_by_order(including_in_flight:, including_processing: false)
      return if order_id.nil?

      fresh_order = Spree::Order.find(order_id)
      return BigDecimal('0') if fresh_order.canceled?

      others = fresh_order.payments.where.not(id: id)
      # A payment Spree is returning pays for nothing.
      returning = others.select(&:unapplied?).map(&:id)
      others = others.where.not(id: returning) if returning.any?
      by_status, awaiting = sibling_amounts(others)
      captured = others.where(status: 'completed')
      owed = fresh_order.total - by_status.fetch('completed', 0) - awaiting +
             Spree::Refund.where(payment_id: captured.select(:id)).sum(:amount) - fresh_order.returned_items_refund_total
      if including_in_flight
        owed -= by_status.fetch('pending', 0) + by_status.fetch('processing', 0)
      elsif including_processing
        owed -= by_status.fetch('processing', 0)
      end

      [owed, BigDecimal('0')].max
    end

    # Sizes a remainder split off a partial capture to what its order still
    # owes beyond its other live payments: voids it when nothing is, so the
    # hold on the customer's money is released, and shrinks it when less is.
    #
    # Read and resized under the order's lock, which a capture holds while it
    # moves a sibling from processing to requested and a dispatch holds while
    # it claims a payment: the owed figure cannot count a sibling twice, and a
    # remainder another run claimed meanwhile keeps the amount it was claimed at.
    #
    # @return [Boolean] whether the remainder still needs authorizing
    def trim_remainder_to_amount_owed!
      voided = false
      outcome = with_order_lock do
        owed = amount_owed_by_order(including_in_flight: true)
        if owed&.zero?
          voided = void_if_unclaimed!
          next :released
        end
        next :authorize if owed.nil? || owed >= amount || resize_if_unclaimed!(owed)

        :claimed
      end
      publish_event('payment.voided') if voided
      outcome == :authorize
    end

    # Row work only — moves the uncaptured remainder onto a new pending
    # payment and shrinks this one to what was captured. The caller authorizes
    # the returned remainder at the gateway afterwards, outside any lock.
    #
    # @return [Spree::Payment, nil] the remainder payment, or nil when fully
    #   captured or when the order can take no more
    def split_uncaptured_amount
      return if uncaptured_amount <= 0

      remainder = owner.payments.new(
        amount: uncaptured_amount,
        payment_method: payment_method,
        source: source,
        initiator: initiator,
        status: 'pending',
        capture_on_dispatch: true
      )
      # The order may now take less than the authorization left over, when its
      # total came down after the payment was authorized.
      remainder.amount = [remainder.amount, remainder.max_amount].min unless grouped?
      if remainder.amount.positive?
        remainder.save!
        carry_splits_to(remainder)
      else
        remainder = nil
      end
      # Bang: a silent failure here would leave this payment at its full amount
      # beside a remainder that also exists, so the group would hold more money
      # than the customer was ever charged.
      update!(amount: captured_amount)
      remainder
    end

    # Hands each order's still-uncaptured share over to the remainder payment.
    #
    # A shared payment covers several orders, so capturing one seller's share
    # shrinks a payment the others are still relying on. Their shares have to
    # move to the remainder with the money, or the sellers who have not shipped
    # would be left pointing at an authorization that no longer holds their
    # amount — unable to capture, and reading as unpaid forever.
    def carry_splits_to(remainder)
      return unless grouped?

      payment_splits.each do |split|
        # What is genuinely still to draw — money a parcel has reserved is
        # mid-charge against *this* payment, so carrying it to the remainder
        # would hand that order its share a second time.
        outstanding = split.undrawn_amount
        next if outstanding <= 0

        Spree::PaymentSplit.create!(
          payment: remainder,
          order_id: split.order_id,
          currency: split.currency,
          authorized_amount: outstanding
        )
        split.update!(authorized_amount: split.authorized_amount - outstanding)
      end
    end

    def editable?
      checkout? || pending?
    end

    def display_source_name
      return if source.blank?

      source_class = source.class
      source_class.respond_to?(:display_name) ? source_class.display_name : source_class.name.demodulize.split(/(?=[A-Z])/).join(' ')
    end

    def source_required?
      return false if skip_source_requirement

      payment_method&.source_required?
    end

    # Records why the gateway refused, in the payment's own metadata. A note
    # is not an update of the payment, so it is written past the callbacks and
    # only touches the payment, as the custom field it replaces did.
    #
    # @param error_message [String, nil] nil when the provider gave only a code
    # @param code [String, nil] the provider's own code for the refusal, kept beside its message
    # @return [void]
    def add_gateway_processing_error(error_message, code: nil)
      entry = { 'message' => error_message.to_s.presence, 'code' => code.to_s.presence }.compact
      return if entry.empty?

      @gateway_processing_error_messages = nil
      key = GATEWAY_PROCESSING_ERRORS_METADATA_KEY
      record = ->(stored) { stored.merge(key => Array.wrap(stored[key]) + [entry]) }

      return self.metadata = record.call(metadata) unless persisted?

      # Onto what is stored now, read under a lock: this copy of the payment
      # may be older than a reference its provider has since written.
      transaction do
        update_columns(metadata: record.call(self.class.unscoped.lock.where(id: id).pick(:metadata) || {}))
      end
      touch
    end

    # @return [Array<String>] every refusal the gateway gave, oldest first
    def gateway_processing_error_messages
      @gateway_processing_error_messages ||=
        legacy_gateway_processing_error_messages + gateway_error_messages_in(metadata[GATEWAY_PROCESSING_ERRORS_METADATA_KEY])
    end

    def has_invalid_status?
      INVALID_STATUSES.include?(status)
    end

    # @deprecated use {#has_invalid_status?} — removed in 6.3
    def has_invalid_state?
      Spree::Deprecation.warn('Spree::Payment#has_invalid_state? is deprecated and will be removed in Spree 6.3. Use #has_invalid_status? instead.')
      has_invalid_status?
    end

    # What this payment was made against — a cart mid-checkout, a single order,
    # or the group a split checkout produced. Everything reading totals,
    # currency or gateway options goes through here rather than through #order,
    # which is nil on a grouped payment.
    #
    # @return [Spree::Cart, Spree::Order, Spree::OrderGroup, nil]
    def owner
      order || cart || order_group
    end

    # Whether Spree returns this payment's money instead of keeping it.
    #
    # @return [Boolean]
    # Whether staff still have to refund this payment at its provider: Spree
    # could not, and records no refund of it yet.
    #
    # @return [Boolean]
    def awaiting_refund_by_hand?
      metadata.to_h.key?(REFUND_BY_HAND) && refunds.none?(&:completed?)
    end

    def unapplied?
      metadata.to_h.key?(UNAPPLIED)
    end

    # @return [void]
    def mark_unapplied!
      return if unapplied?

      update_columns(metadata: metadata.to_h.merge(UNAPPLIED => true), updated_at: Time.current)
    end

    # @return [Boolean] whether this payment covers several orders placed in one
    #   checkout, in which case its per-order shares are {#payment_splits}
    def grouped?
      order_group_id.present?
    end

    # Bridge for legacy callers assigning +current_order+ (now a Spree::Cart)
    # to the order association — routes carts to the cart FK instead.
    def order=(record)
      if record.is_a?(Spree::Cart)
        self.cart = record
        super(nil)
      else
        super
      end
    end

    def profiles_supported?
      payment_method.respond_to?(:payment_profiles_supported?) && payment_method.payment_profiles_supported?
    end

    # Stores the payment source at the gateway for later off-session use.
    # Gateway I/O — creation flows that take raw card data call this
    # explicitly after the payment commits, on the same in-memory instance
    # (the card number never persists, and some gateways need it). Session
    # gateways store profile ids during source creation and never call this.
    def create_payment_profile
      # Don't attempt to create on bad payments.
      return if has_invalid_status?
      # Payment profile cannot be created without source
      return unless source
      # Imported payments shouldn't create a payment profile.
      # Imported is only available on Spree::CreditCard, non-credit card payments should not have this attribute.
      return if source.respond_to?(:imported) && source.imported

      payment_method.create_profile(self)
    rescue Spree::PaymentConnectionError => e
      gateway_error e
    end

    private

    # Errors a store has not yet moved out of the custom field they were kept
    # in before 6.1. Removed in 6.4.
    def legacy_gateway_processing_error_messages
      return [] unless persisted?

      legacy = get_custom_field(LEGACY_GATEWAY_PROCESSING_ERRORS_CUSTOM_FIELD_KEY)
      return [] if legacy.nil?

      Spree::Deprecation.warn(
        'Reading payment gateway errors from the gateway.processing_errors custom field is deprecated and will be removed in Spree 6.4. ' \
        'Run the move_core_data_out_of_custom_fields upgrade step (`spree upgrade`) to move them to payment metadata.'
      )
      gateway_error_messages_in(JSON.parse(legacy.value.to_s))
    rescue JSON::ParserError
      []
    end

    # Metadata is free-form, so the key may hold something an integration
    # wrote: only the `{ 'message' => }` entries Spree records are read.
    def gateway_error_messages_in(entries)
      Array.wrap(entries).filter_map { |entry| entry['message'] if entry.is_a?(Hash) }
    end

    # Session-created payments never pass through the gateway response path
    # that normally sets these codes, so the gateway gets asked at creation.
    # Codes already assigned (the response path runs before save) win.
    def assign_risk_codes_from_source
      return if source.blank?
      return if avs_response.present? && cvv_response_code.present?

      codes = payment_method&.risk_codes_for(source)
      return if codes.blank?

      self.avs_response ||= codes[:avs_response]
      self.cvv_response_code ||= codes[:cvv_response_code]
    end

    def exactly_one_owner
      errors.add(:base, :exactly_one_of_cart_or_order, message: I18n.t('spree.errors.messages.exactly_one_of_cart_or_order')) unless [order, cart, order_group].compact.one?
    end

    def set_amount
      self.amount = owner.total - owner.payment_total
    end

    # One statement for every sum, so a sibling moving between statuses
    # between two reads is counted once: not dropped from both the completed
    # and the in-flight sums, nor counted both as in flight (processing) and
    # as awaiting its provider (requested).
    #
    # @return [Array(Hash{String => BigDecimal}, BigDecimal)] the amounts by
    #   status, and the captures sent to a provider that confirms them by
    #   webhook, which count as collected already
    def sibling_amounts(others)
      events = Spree::PaymentCaptureEvent.arel_table
      awaiting_sql = events.project(events[:amount].sum).
                     where(events[:payment_id].eq(Spree::Payment.arel_table[:id]).and(events[:status].eq('requested')))
      rows = others.where(status: %w[completed pending processing requested]).
             pluck(:status, :amount, Arel::Nodes::Grouping.new(awaiting_sql))

      by_status = Hash.new(BigDecimal('0'))
      awaiting = BigDecimal('0')
      rows.each do |status, amount, requested|
        by_status[status] += amount unless status == 'requested'
        awaiting += BigDecimal(requested.to_s) if requested
      end
      [by_status, awaiting]
    end

    def with_order_lock(&)
      order_id ? Spree::Order.find(order_id).with_lock(&) : yield
    end

    def amount_must_be_less_than_or_equal_to_max_amount
      errors.add(:amount, :greater_than_max_amount, max_amount: max_amount) if amount > max_amount
    end

    def validate_source
      if source && !source.valid?
        source.errors.map { |error| { field: error.attribute, message: error&.message } }.each do |err|
          next if err[:field].blank? || err[:message].blank?

          add_source_error(err[:field], err[:message])
        end
      end
      !errors.present?
    end

    def payment_method_available_for_order
      return if payment_method.blank?
      return if owner.blank?

      errors.add(:payment_method, :invalid) if !payment_method.available_for_order?(owner) || !payment_method.available_for_store?(owner.store)
    end

    def add_source_error(field, message)
      field_name = source.class.human_attribute_name(field)
      errors.add(source.class.model_name.human, "#{field_name} #{message}")
    end




    def recalculate_owner_totals
      return if owner.blank?

      owner.refresh_payment_total!
      owner.update_statuses! if owner.is_a?(Spree::Order) && owner.completed?
    end

    # @deprecated The order recomputes itself from payment events —
    #   Spree::Orders::UpdateStatuses writes statuses, the totals workflow
    #   writes payment_total. Removed in 7.0.
    def update_order
      Spree::Deprecation.warn('Spree::Payment#update_order is deprecated and will be removed in Spree 7.0. The order recomputes from payment events; call owner.recalculate_totals! to force it.')
      owner&.recalculate_totals!
    end

    def create_eligible_credit_event
      # When cancelling an order, a payment with the negative amount
      # of the payment total is created to refund the customer. That
      # payment has a source of itself (Spree::Payment) no matter the
      # type of payment getting refunded, hence the additional check
      # if the source is a store credit.
      return unless store_credit? && source.is_a?(Spree::StoreCredit)

      # creates the store credit event
      source.update!(action: Spree::StoreCredit::ELIGIBLE_ACTION,
                                action_amount: amount,
                                action_authorization_code: response_code)
    end

    # A buyer who picks another way to pay at checkout replaces the attempt
    # they started, so a cart keeps one live payment. An order is paid from
    # the back office, where each payment recorded is money the merchant
    # means to collect alongside the others.
    def invalidate_old_payments
      # invalid payment or store_credit payment shouldn't invalidate other payment types
      return if has_invalid_status? || store_credit?
      return unless owner.is_a?(Spree::Cart)

      owner.payments.with_state('checkout').where.not(id: id).each do |payment|
        payment.invalidate! unless payment.store_credit?
      end
    end
  end
end
