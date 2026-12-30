module Spree
  class PaymentSession < Spree.base_class
    has_prefix_id :ps

    acts_as_paranoid

    self.event_prefix = 'payment_session'

    publishes_lifecycle_events
    publishes_events :canceled, :completed, :expired, :failed, :processing

    belongs_to :order, class_name: 'Spree::Order', optional: true
    belongs_to :cart, class_name: 'Spree::Cart', optional: true, inverse_of: :payment_sessions
    belongs_to :payment_method, class_name: 'Spree::PaymentMethod'
    belongs_to :customer, class_name: Spree.customer_class.to_s, optional: true

    has_one :payment, class_name: 'Spree::Payment',
            foreign_key: :response_code,
            primary_key: :external_id

    validates :external_id, :status, :currency, presence: true
    validate :exactly_one_owner
    validates :external_id, uniqueness: { scope: [:order_id, :payment_method_id] }
    validates :amount, presence: true, numericality: { greater_than: 0 }

    include Spree::PaymentSessionTransitions

    # Statuses after which a session's intent can no longer take money:
    # placement cancels the provider intent, and an expired session's intent
    # is gone. A failed session is not one of them — a declined confirm can
    # leave its intent payable (see +unused+).
    RETIRED_STATUSES = %w[canceled expired].freeze

    # What the provider reports it took, in the metadata a gateway settles
    # with or a webhook outcome carries: 'amount' (a decimal string in major
    # units), 'currency', and 'reference', the provider's id for the charge or
    # capture. Settlement checks the first two against the session, and a
    # later failure names the payment by the third. A capture taken from an
    # authorization also names that authorization's reference under
    # 'authorization'.
    PROVIDER_KEYS = %w[amount currency reference authorization].freeze

    # The provider took another amount or currency than the session asked for.
    class SettlementMismatch < StandardError; end

    scope :not_expired, -> { where('expires_at IS NULL OR expires_at > ?', Time.current) }
    scope :active, -> { not_expired.where(status: %w[pending processing]) }
    # A declined confirm marks the session failed while its intent can still
    # be paid, so placement has to cancel those too.
    scope :unused, -> { where(status: %w[pending failed]).where.missing(:payment) }
    # Codes are compared ignoring case: the API keeps a lower-case code as sent.
    scope :in_other_currency_than, ->(currency) { where.not(arel_table[:currency].lower.eq(currency.to_s.downcase)) }

    before_validation :set_defaults_from_order, on: :create

    # Whether what this session answers may unlock the payment methods its
    # customer saved with the provider. An application acting for the customer
    # reaches only sessions opened without that, so one a gateway did not
    # record stays closed to it.
    attr_readonly :customer_profile_attached

    delegate :store, to: :owner

    def amount_in_cents
      money.cents
    end

    def money
      @money ||= Spree::Money.new(amount, currency: currency)
    end

    def expired?
      expires_at.present? && expires_at <= Time.current
    end

    # Creates or finds the Spree::Payment record for this session.
    # Gateway subclasses can override this in their PaymentSession subclass
    # to handle gateway-specific source creation (credit cards, wallets, etc).
    #
    # @param metadata [Hash] gateway-specific metadata
    # @return [Spree::Payment] the payment record
    # The payment settled from this session: its owner's payment under the
    # session's payment method carrying the gateway's identifier, the row
    # find_or_create_payment! creates. The +payment+ association matches the
    # identifier alone, which gateways only keep unique per payment method,
    # so it can return another method's or another owner's payment.
    #
    # @return [Spree::Payment, nil]
    def own_payment
      return unless persisted?

      payments_owner&.payments&.find_by(payment_method_id: payment_method_id, response_code: external_id)
    end

    def find_or_create_payment!(metadata = {})
      # An unsaved session has no identity to key a payment to, and nothing
      # has settled against it.
      return unless persisted?

      # Session payments carry no Spree-side source unless the gateway builds
      # one, so the requirement is skipped on every load, not just at creation
      # — a later capture webhook transitions the same row and would otherwise
      # fail source validation.
      existing = own_payment
      if existing
        recheck_provider_report(existing, metadata.to_h.stringify_keys)
        return skip_source_requirement(existing)
      end

      # Keyed on the gateway's own identifier alone. Never on the amount: a
      # session whose amount moved is still the same intent, and a second row
      # for it would both double the order's money and collide with the unique
      # index on (owner, payment_method, response_code).
      created = payments_owner.payments.find_or_create_by!(
        payment_method: payment_method,
        response_code: external_id
      ) do |new_payment|
        new_payment.amount = amount
        new_payment.skip_source_requirement = true
        new_payment.skip_amount_limit = true
        new_payment.source = payment_source_for_settlement
        reported = metadata.to_h.stringify_keys
        apply_settlement_metadata(new_payment, reported.except(*PROVIDER_KEYS))
        record_what_provider_took(new_payment, reported)
        # Not what the session asked for, in another currency than the
        # owner's, or more than the owner still owes, such as a second session
        # paid after the order was placed: recorded, then returned.
        unless @settlement_mismatch.nil? && applies_to_owner?
          new_payment.metadata = new_payment.metadata.to_h.merge(Spree::Payment::UNAPPLIED => true)
        end
      end

      skip_source_requirement(created)
    rescue ActiveRecord::RecordNotUnique
      # The webhook and the customer's synchronous return race by design;
      # whoever loses the insert finds the row the winner created.
      skip_source_requirement(
        payments_owner.payments.find_by!(
          payment_method: payment_method,
          response_code: external_id
        )
      )
    end

    # The payment source to attach when the payment row is first created.
    # Gateways holding the instrument (a card, a mandate) build one here so
    # the payment shows a brand and last four digits; those with nothing to
    # represent return nil and the payment stands on its own.
    #
    # Called inside the settlement lock, so it must not perform provider I/O
    # — warm anything it needs in +prepare_for_settlement!+.
    #
    # @return [Spree::PaymentSource, nil]
    def payment_source_for_settlement
      nil
    end

    # Records gateway-specific detail on the new payment. Overridden by
    # gateways that carry references worth keeping (a charge id, a mandate).
    #
    # @param payment [Spree::Payment] unsaved
    # @param metadata [Hash] whatever the settling caller passed
    # @return [void]
    def apply_settlement_metadata(payment, metadata)
      payment.metadata.merge!(metadata.stringify_keys) if metadata.present?
    end

    # The provider's id for the capture when the payment settles as captured,
    # written on its capture event so a late capture failure can find it.
    # Called inside the settlement lock, so it must not perform provider I/O.
    #
    # @param payment [Spree::Payment] the payment being settled
    # @return [String, nil]
    def capture_reference_for_settlement(_payment)
      nil
    end

    # Whether a +:refused+ webhook, or a +:failed+ one once the session has a
    # payment, names this session's payment, read when the job runs rather
    # than when the delivery is parsed: the outcome's 'reference' must be the
    # one the payment settled with, or a capture taken later from it, so a
    # late decline of an earlier attempt fails nothing. Gateways may narrow it
    # further.
    #
    # @param payment [Spree::Payment] the session's own payment
    # @param metadata [Hash] the outcome's metadata
    # @return [Boolean]
    def refused_payment?(payment, metadata)
      reported = metadata.to_h.stringify_keys['reference'].to_s
      held = payment.metadata.to_h.values_at(Spree::Payment::PROVIDER_REFERENCE, Spree::Payment::PROVIDER_CAPTURE_REFERENCE)
      reported.present? && held.include?(reported)
    end

    # Fetches whatever settlement will need from the provider, so a caller
    # that settles inside a lock (the webhook path) holds it across no
    # provider I/O. Gateway session subclasses override; no-op by default.
    #
    # @return [Spree::PaymentSession] self
    def prepare_for_settlement!
      self
    end

    # The one place a session settles its payment — used by both routes a
    # settled session is noticed on (the storefront confirm call and the
    # gateway webhook), so the two can never drift apart.
    #
    # Serialized on the owner's row: the two routes can race, and the
    # completed? guard alone is check-then-act — two concurrent settlements
    # would each record a capture event, doubling captured_amount. The lock
    # wraps only the local settlement, never gateway I/O — callers fetch
    # provider data first (the confirm path as it verifies the session, the
    # webhook path via prepare_for_settlement!) — and nests as a no-op inside
    # HandleWebhook's own owner lock.
    #
    # @param captured [Boolean] whether the gateway reports the funds as
    #   captured; false means authorized only, so the payment pends
    # @param metadata [Hash] gateway-specific metadata for payment creation,
    #   and what the provider took (see PROVIDER_KEYS)
    # @return [Spree::Payment, nil]
    def settle_payment!(captured:, metadata: {})
      @settlement_mismatch = nil
      settled = owner.with_lock do
        # A split checkout's sessions all read what the whole group owes.
        payments_owner.lock! unless payments_owner == owner
        settled_payment = find_or_create_payment!(metadata)
        return_payment_taken_after_failure(settled_payment, metadata) if captured

        if settled_payment.present?
          # DB-state recheck, deliberately not a reload — the payment may have
          # been cached on this instance before the lock (a concurrent
          # settlement could have completed it), but reload would discard
          # in-memory state like skip_source_requirement.
          # A requested payment waits on its provider's answer to a capture or
          # void, so a redelivered authorization must not move it, and one
          # voided or returned is never confirmed again.
          left_alone = Spree::Payment::SETTLED_OR_WAITING_STATUSES + %w[void invalid]
          already_settled = settled_payment.status.in?(left_alone) ||
                            Spree::Payment.exists?(id: settled_payment.id, status: left_alone)

          settled_payment.confirm!(captured: captured, capture_reference: capture_reference_for_settlement(settled_payment)) unless already_settled
        end

        settled_payment
      end
      report_settlement_mismatch
      settled
    end

    # Fails the session and keeps the declined attempt as a failed payment,
    # the record a declined direct charge leaves, so reports count it. Only
    # the writer that moved the session records it, so a redelivered failure
    # adds nothing.
    #
    # @param failure_kind [Symbol, String, nil] why the provider declined, one
    #   of {Spree::PaymentResponse::FAILURE_KINDS}; anything else is +declined+
    # @param reason [String, nil] the provider's own message, which staff see
    #   on the failed payment
    # @param reason_code [String, nil] the provider's own code for the decline,
    #   kept beside its message
    # @param reference [String, nil] the provider's reference for the declined
    #   attempt, so the same refusal reported again is not kept twice
    # @param record_attempt [Boolean] false when the provider reports each
    #   refused attempt on its own, so failing the session adds no payment
    # @return [Boolean] whether the session was failed
    def fail(failure_kind: nil, reason: nil, reason_code: nil, reference: nil, record_attempt: true)
      return false unless super()

      record_failed_payment(failure_kind: failure_kind, reason: reason, reason_code: reason_code, reference: reference) if record_attempt
      true
    end

    # The provider's reference for an attempt a +:refused+ webhook reports
    # that is not this session's payment: one refused at checkout. Providers
    # that report such refusals override it; nil keeps the refusal unrecorded.
    #
    # @param _metadata [Hash] the webhook's metadata
    # @return [String, nil]
    def refused_attempt_reference(_metadata)
      nil
    end

    # Keeps an attempt refused at checkout as a failed payment, leaving the
    # session alone since the buyer may still pay in it.
    #
    # @param reference [String] the provider's reference for the attempt
    # @param failure_kind [Symbol, String, nil] see #fail
    # @param reason [String, nil] see #fail
    # @param reason_code [String, nil] see #fail
    # @return [void]
    def record_refused_attempt(reference, failure_kind: nil, reason: nil, reason_code: nil)
      record_failed_payment(failure_kind: failure_kind, reason: reason, reason_code: reason_code, reference: reference)
    end

    # Fails a still-open session whose own payment failed, recording nothing
    # more: the failed payment is the record of the attempt.
    #
    # @return [Boolean] whether the session was failed
    def fail_with_payment
      return false unless transition_to('failed', from: %w[pending processing])

      publish_failed_event
      true
    end

    # Cancels a session whose payment Spree returned, from any status but
    # expired, so its cart is free for a new one.
    #
    # @return [Boolean] false when it was already canceled or expired
    def cancel_returned
      return false unless transition_to('canceled', from: %w[pending processing completed failed])

      publish_canceled_event
      true
    end

    # @return [Spree::Cart, Spree::Order, nil]
    def owner
      order || cart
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

    # @param owner [Spree::Cart, Spree::Order]
    # @return [Spree::Cart, Spree::Order, Spree::OrderGroup] what the owner's payments are recorded on
    def self.payments_owner_for(owner)
      owner.is_a?(Spree::Order) && owner.grouped? ? owner.order_group : owner
    end

    # The total less every live payment already against it, authorised or
    # captured, and what has been refunded from them; for a split checkout,
    # the whole group's.
    #
    # @param owner [Spree::Cart, Spree::Order]
    # @return [BigDecimal]
    def self.amount_still_owed(owner)
      # Read as Order#outstanding_balance is: a canceled order owes nothing.
      return 0.to_d if owner.is_a?(Spree::Order) && owner.canceled?

      holder = payments_owner_for(owner)
      live = holder.payments.valid
      # A cart's checkout payment is replaced by this one (Payment#invalidate_old_payments), so it does not count.
      live = live.where.not(status: 'checkout').or(live.store_credits) if holder.is_a?(Spree::Cart)
      # Nor does one Spree is returning, so a buyer who pays again keeps that payment.
      live = live.reject(&:unapplied?)
      owed = holder.total - live.sum(&:amount) + Spree::Refund.completed_or_unset.where(payment_id: live.map(&:id)).sum(:amount)
      # A refund for returned goods settled what was owed for them, as Payment#max_amount has it.
      holder.respond_to?(:returned_items_refund_total) ? owed - holder.returned_items_refund_total : owed
    end

    # Assigns the owning record to the matching association (cart or order),
    # clearing the other one. Lets gateways stay owner-agnostic.
    #
    # @param record [Spree::Cart, Spree::Order]
    def owner=(record)
      if record.is_a?(Spree::Cart)
        self.cart = record
        self.order = nil
      else
        self.order = record
        self.cart = nil
      end
    end

    private

    # Where this session's money is recorded: a split checkout moves its
    # order's payments to the order group (Spree::Order#settlement_payments).
    def payments_owner
      self.class.payments_owner_for(owner)
    end

    # Whether this session's money can pay its owner: taken in the owner's
    # currency (a cart can change currency after the session opened), and no
    # more than the owner still owes.
    def applies_to_owner?
      currency.to_s.casecmp?(payments_owner.currency.to_s) && amount <= self.class.amount_still_owed(owner)
    end

    # Keeps the provider's reference, and records a payment that is not what
    # the session asked for at what the provider took: its amount, or, in
    # another currency, that currency, since Spree holds no amount in it.
    def record_what_provider_took(payment, reported)
      if reported['reference'].present?
        payment.metadata = payment.metadata.to_h.merge(Spree::Payment::PROVIDER_REFERENCE => reported['reference'].to_s)
      end
      return if reported['amount'].blank? && reported['currency'].blank?

      taken = reported_amount(reported)
      taken_in = reported['currency'].presence&.to_s&.upcase || currency.to_s.upcase
      # An amount that cannot be read is not the session's either.
      return if taken_in.casecmp?(currency.to_s) && (reported['amount'].blank? || taken == amount)

      @settlement_mismatch = "Payment session #{id} took #{reported['amount'] || '?'} #{taken_in} " \
                             "for #{amount.to_d.to_s('F')} #{currency}, so it is being returned"
      if !taken_in.casecmp?(currency.to_s)
        payment.metadata = payment.metadata.to_h.merge(Spree::Payment::PROVIDER_CURRENCY => taken_in)
      elsif taken&.positive?
        payment.amount = taken
      end
    end

    # A payment created from a report that named no amount, such as one Adyen
    # had only received, is checked against the report that settles it. Not
    # once it is settled or already being returned, nor by a report about
    # another charge or authorization, such as a late one for an expired
    # authorization the provider replaced.
    def recheck_provider_report(payment, reported)
      return if payment.unapplied? || !payment.status.in?(%w[checkout pending])

      held = payment.metadata.to_h[Spree::Payment::PROVIDER_REFERENCE]
      if held.present? && reported['reference'].present? && held != reported['reference'].to_s
        return unless reported['authorization'].to_s == held

        return record_capture_of_held_authorization(payment, reported)
      end

      return_if_not_what_was_asked(payment, reported)
    end

    # A capture taken at the provider from the authorization the payment
    # holds, which may be for less than was authorized: the payment is what
    # was captured, and keeps the capture's id. More than the session asked
    # for, in another currency, or for an amount that cannot be read, it is
    # not the payment's.
    def record_capture_of_held_authorization(payment, reported)
      taken = reported_amount(reported)
      in_currency = reported['currency'].blank? || reported['currency'].to_s.casecmp?(currency.to_s)
      return return_if_not_what_was_asked(payment, reported) unless in_currency && taken&.positive? && taken <= amount

      metadata = payment.metadata.to_h.merge(Spree::Payment::PROVIDER_CAPTURE_REFERENCE => reported['reference'].to_s)
      payment.update_columns(amount: taken, metadata: metadata, updated_at: Time.current)
    end

    # Money taken on a payment that already failed, such as a retry the
    # provider accepted before Spree's cancel reached it. The order was worked
    # out again for the failure, so the money is recorded, not applied, and
    # returned. A report of the charge that failed moves nothing.
    def return_payment_taken_after_failure(payment, metadata)
      return unless payment&.failed?

      reported = metadata.to_h.stringify_keys
      return if reported['reference'].blank? || reported['reference'].to_s == payment.metadata.to_h[Spree::Payment::PROVIDER_REFERENCE]

      record_what_provider_took(payment, reported)
      # What it holds may be an earlier partial capture's amount, while this one took the session's.
      taken = reported_amount(reported)
      payment.amount = taken if taken&.positive? && !payment.metadata.to_h.key?(Spree::Payment::PROVIDER_CURRENCY)
      @settlement_mismatch = "Payment session #{id} took a payment after its payment failed, so it is being returned"
      payment.metadata = payment.metadata.to_h.merge(Spree::Payment::UNAPPLIED => true)
      payment.update_columns(status: 'processing', amount: payment.amount, metadata: payment.metadata, updated_at: Time.current)
    end

    def return_if_not_what_was_asked(payment, reported)
      before = [payment.amount, payment.metadata.to_h]
      record_what_provider_took(payment, reported)
      payment.metadata = payment.metadata.to_h.merge(Spree::Payment::UNAPPLIED => true) if @settlement_mismatch
      return if [payment.amount, payment.metadata.to_h] == before

      payment.update_columns(amount: payment.amount, metadata: payment.metadata, updated_at: Time.current)
    end

    # nil when the provider named no amount, or one that cannot be read.
    def reported_amount(reported)
      BigDecimal(reported['amount'].to_s, exception: false) if reported['amount'].present?
    end

    # After the lock: a settlement rolled back reports nothing.
    def report_settlement_mismatch
      return if @settlement_mismatch.nil?

      Rails.error.report(
        SettlementMismatch.new(@settlement_mismatch),
        handled: true, severity: :warning,
        context: { payment_session_id: id, payment_session_external_id: external_id },
        source: 'spree.payment_sessions.settle'
      )
    end

    # Only for payments with no Spree-side source — a gateway that does record
    # one (Stripe's card sources) leaves it untouched.
    def skip_source_requirement(payment_record)
      payment_record.skip_source_requirement = true if payment_record&.source.blank?
      payment_record
    end

    # The payment carries no gateway identifier: settlement finds the
    # session's payment by it, and a retry that pays the same intent must get
    # its own row. Saved without validation because it records an attempt
    # that already happened — the checks on a payment about to be taken (the
    # amount still owed, the method still offered) do not apply. Failing to
    # record it must not undo the failed session, nor raise out of +fail+.
    #
    # Built apart from the owner's +payments+ collection: a row that fails to
    # save must not linger there for the owner's next save to autosave.
    def record_failed_payment(failure_kind:, reason:, reason_code: nil, reference: nil)
      return if owner.nil?

      Rails.error.handle(StandardError, context: { payment_session_id: id }, source: 'spree.payments') do
        Spree::Payment.transaction(requires_new: true) do
          # Cart completion moves the session and its payments to the order
          # under the cart's lock, so the owner is read again once it is held;
          # a redelivery racing this one also sees its payment.
          owner.class.lock.where(id: owner.id).pick(:id)
          order_id, cart_id = self.class.unscoped.where(id: id).pick(:order_id, :cart_id)
          next if reference.present? &&
                  Spree::Payment.unscoped.exists?(payment_method_id: payment_method_id, status: 'failed', response_code: reference)

          payment = Spree::Payment.new(
            order_id: order_id,
            cart_id: cart_id,
            payment_method: payment_method,
            amount: amount,
            status: 'failed',
            response_code: reference.presence,
            failure_kind: Spree::PaymentResponse.normalize_failure_kind(failure_kind).to_s,
            skip_source_requirement: true
          )
          payment.add_gateway_processing_error(reason, code: reason_code)
          payment.save!(validate: false)
        end
      end
    end

    def exactly_one_owner
      errors.add(:base, :exactly_one_of_cart_or_order, message: I18n.t('spree.errors.messages.exactly_one_of_cart_or_order')) unless [order, cart].compact.one?
    end

    def publish_processing_event
      publish_event('payment_session.processing')
    end

    def publish_completed_event
      publish_event('payment_session.completed')
    end

    def publish_failed_event
      publish_event('payment_session.failed')
    end

    def publish_canceled_event
      publish_event('payment_session.canceled')
    end

    def publish_expired_event
      publish_event('payment_session.expired')
    end

    def set_defaults_from_order
      return unless owner

      self.amount ||= owner.total_minus_store_credits if amount.blank? || amount.zero?
      self.currency ||= owner.currency
      self.customer ||= owner.customer
    end
  end
end
