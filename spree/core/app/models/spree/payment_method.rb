module Spree
  class PaymentMethod < Spree.base_class
    has_prefix_id :pm  # Stripe: pm_

    acts_as_paranoid
    # Scoped like every other store-owned list (Collection, Market,
    # PriceList): without it, position assignment and reordering shift rows
    # across ALL stores.
    acts_as_list scope: :store_id

    include Spree::SingleStoreResource
    include Spree::HasListPosition
    include Spree::StorePreferences
    include Spree::HasCustomFields
    include Spree::Metadata
    include Spree::SecretPreferences
    include Spree::CaptureMethod
    include Spree::ProviderListing
    if defined?(Spree::Security::PaymentMethods)
      include Spree::Security::PaymentMethods
    end

    # Whether authorize, purchase, capture and credit take the amount as a
    # Spree::Money (amount and currency) and convert it to the provider's own
    # unit. Methods that have not opted in receive an integer in hundredths of
    # the currency, which is wrong for yen and dinar; that bridge is removed in
    # Spree 6.5.
    class_attribute :accepts_money_amounts, default: false, instance_writer: false

    # Blank falls back to the store, so a method only overrides when a merchant
    # deliberately picks one — the meaning the auto_capture boolean already had.
    normalizes :capture_method, with: ->(value) { value.presence }

    validates :capture_method, inclusion: { in: Spree::CaptureMethod::CAPTURE_METHODS }, allow_nil: true

    # Internal keeps it out of the provider's settings form: it is read and
    # written as #agent_payments_enabled.
    preference :agent_payments_enabled, :boolean, default: false, internal: true
    exposes_preferences :agent_payments_enabled

    def agent_payments_enabled=(value)
      @agent_payments_switch_assigned = true
      self.preferred_agent_payments_enabled = value
    end

    # Merged before validation, so the requirements are checked on what the
    # save writes, and again under the lock the write holds.
    before_validation :merge_preferences_into_stored, on: :update, if: :preferences_to_merge?
    before_update :merge_preferences_into_stored, if: :preferences_to_merge?
    validate :agent_payments_can_be_enabled, if: :enabling_agent_payments?
    after_save :forget_merged_preferences

    # Provider subclasses override the payment-session methods wholesale, so
    # tracing instrumentation must be prepended to each subclass — prepended
    # to this base class it would sit below the override and never run.
    #
    # @param subclass [Class] the inheriting payment method class
    # @return [void]
    def self.inherited(subclass)
      super
      subclass.prepend(Spree::PaymentMethod::SessionInstrumentation)
      subclass.prepend(Spree::PaymentMethod::AgentInstrumentGuard)
    end

    scope :active,    -> { where(active: true).order(position: :asc) }
    # Every tri-state display_on value passed the old filter, so availability
    # only ever meant "active".
    scope :available, -> { active }
    scope :store_credit, -> { where(type: 'Spree::PaymentMethod::StoreCredit') }

    # Customer-facing methods vs backoffice-only ones (manual check entry,
    # internal wire transfers). The backoffice always sees every method.
    scope :storefront_visible, -> { where(storefront_visible: true) }
    scope :admin_only, -> { where(storefront_visible: false) }

    # Real columns, so admin clients filter them directly — no ransacker needed.
    self.whitelisted_ransackable_attributes = %w[storefront_visible active type]
    search_by :name

    after_initialize :set_name, if: :new_record?

    validates :name, presence: true
    validates_store_uniqueness :name
    validates :store, presence: true
    validates :storefront_visible, inclusion: { in: [true, false] }
    normalizes :name, with: ->(value) { value&.to_s&.squish&.presence }


    has_many :payments, class_name: 'Spree::Payment', inverse_of: :payment_method, dependent: :nullify
    has_many :credit_cards, class_name: 'Spree::CreditCard', dependent: :destroy # CCs are soft deleted

    has_many :payment_sessions, class_name: 'Spree::PaymentSession', dependent: :destroy
    has_many :payment_setup_sessions, class_name: 'Spree::PaymentSetupSession', dependent: :destroy
    has_many :gateway_customers, class_name: 'Spree::GatewayCustomer', dependent: :destroy
    has_many :payment_method_rules, class_name: 'Spree::PaymentMethodRule',
                                    dependent: :destroy, inverse_of: :payment_method

    after_save :apply_pending_rules, if: -> { @pending_payment_method_rules.present? }

    def self.providers
      Spree.payment_methods
    end

    # Gateways predate `registers_subclasses_via` and expose their registry as
    # `providers`; declaring it keeps subclass resolution to a single rule.
    registers_subclasses_via { providers }

    # Whether this method is backed by an external payment provider (Stripe,
    # Adyen…) rather than handled by the store itself (check, store credit).
    # Only third-party methods are listed under Settings → Integrations.
    #
    # @return [Boolean]
    def self.third_party?
      false
    end

    # @return [Hash] the listing attributes, plus whether the method is third-party
    def self.provider_listing
      super.merge(third_party: third_party?)
    end

    def provider_class
      raise ::NotImplementedError, 'You must implement provider_class method for this gateway.'
    end

    # The class that will process payments for this payment type, used for @payment.source
    # e.g. CreditCard in the case of a the Gateway payment type
    # nil means the payment method doesn't require a source e.g. check
    def payment_source_class
      return unless source_required?

      raise ::NotImplementedError, 'You must implement payment_source_class method for this gateway.'
    end

    # The class used for payment sessions with this payment method.
    # Override in gateway subclasses to provide a provider-specific session class
    # that inherits from Spree::PaymentSession (STI).
    # nil means the payment method doesn't support payment sessions.
    def payment_session_class
      nil
    end

    # Risk codes the gateway can derive from a payment source — the address and
    # card-verification check results the provider recorded when the source was
    # created. Payment assigns them at creation when the gateway response path
    # did not supply any, so session-created payments still feed
    # +Spree::Payment.risky+ and order risk analysis.
    #
    # Override in gateway subclasses that store check results on their sources.
    #
    # @param _source [Spree::PaymentSource, Spree::CreditCard]
    # @return [Hash, nil] +{ avs_response:, cvv_response_code: }+ or nil
    def risk_codes_for(_source)
      nil
    end

    # Whether this method can charge a saved payment source with no buyer
    # present, as staff do from the admin and subscription renewals need. A
    # method that needs a source and answers false is not offered a saved one.
    # A gateway that answers true promises that:
    #
    # - #authorize and #purchase charge a saved source without a session, and
    #   map the +initiator: :merchant+ gateway option to the provider's flag
    #   for a merchant-initiated charge;
    # - #create_payment_session accepts +save_for_unattended_payments: true+
    #   and saves the buyer's source so it can be charged that way;
    # - a failed charge answers a {Spree::PaymentResponse#failure_kind}.
    #
    # @return [Boolean]
    def unattended_payments_supported?
      false
    end

    # Whether this method can open a payment session apart from the customer's
    # profile at the provider. An application acting for a customer, such as a
    # shopping agent, only gets such sessions, and none from a method that
    # answers false. A gateway that answers true promises that:
    #
    # - #create_payment_session accepts +attach_customer_profile: false+ and
    #   records it as the session's +customer_profile_attached+;
    # - such a session neither shows nor charges what the customer saved with
    #   the provider, and saves nothing to their profile, however it is updated
    #   and completed later.
    #
    # @return [Boolean]
    def payment_sessions_without_customer_profile_supported?
      false
    end

    # Whether shoppers' AI agents can pay with this method at all. Only a
    # method that answers true can have agent payments turned on, and the
    # Admin API reports it so the dashboard offers the switch only there. A
    # gateway that answers true overrides {#agent_payment_handlers}, and
    # usually {#agent_payment_requirements} and {#test_agent_payment}.
    #
    # @return [Boolean]
    def agent_payments_supported?
      false
    end

    # The UCP payment handlers this method can offer to shoppers' AI agents;
    # a provider gem overrides it. Built from stored values only, never by
    # calling the provider: the Store API serializes the offered ones inside
    # every cart, payment and payment session.
    #
    # @return [Array<Spree::AgentPayments::Handler>]
    def agent_payment_handlers
      []
    end

    # What the provider still needs before agents can pay with this method,
    # such as an account profile. A provider gem overrides it, and may call
    # its provider to answer.
    #
    # @return [Array<Spree::AgentPayments::Requirement>]
    def agent_payment_requirements
      []
    end

    # Runs a payment in the provider's test mode that creates no order, so a
    # merchant can check the setup. A provider gem overrides it, and answers
    # +unsupported+ outside its test mode.
    #
    # @return [Spree::AgentPayments::TestPayment]
    def test_agent_payment
      Spree::AgentPayments::TestPayment.new(status: 'unsupported', message: I18n.t('spree.agent_payments.test_unsupported'))
    end

    # What agents are offered: nothing unless the method supports agent
    # payments, is active and the merchant turned them on. Provider gems never repeat the check.
    # It reads no requirement, so it never calls the provider.
    #
    # @return [Array<Spree::AgentPayments::Handler>]
    def offered_agent_payment_handlers
      return [] unless active? && agent_payments_supported? && agent_payments_enabled?

      # A handler missing its name, id or version would only confuse an agent.
      agent_payment_handlers.select(&:valid?)
    end

    # Whether a payment session may take this +external_data+: one with no
    # agent instrument, or one whose instrument's +handler_id+ names a handler
    # this method offers now. Any Store API caller can send +external_data+.
    #
    # @param external_data [Hash, ActionController::Parameters, nil]
    # @return [Boolean]
    def agent_instrument_allowed?(external_data)
      return true unless external_data.respond_to?(:key?)

      data = external_data.respond_to?(:to_unsafe_h) ? external_data.to_unsafe_h : external_data.to_h.with_indifferent_access
      return true unless data.key?(:agent_instrument)

      instrument = data[:agent_instrument]
      return false unless instrument.is_a?(Hash) && instrument[:handler_id].present?

      offered_agent_payment_handlers.any? { |handler| handler.id == instrument[:handler_id].to_s }
    end

    # {#agent_payment_requirements} for a reader that must not fail with the
    # provider: a refusal is answered as one unmet requirement in the
    # provider's words, any other error the same way once reported.
    #
    # @return [Array<Spree::AgentPayments::Requirement>]
    def checked_agent_payment_requirements
      agent_payment_requirements
    rescue StandardError => e
      [Spree::AgentPayments::Requirement.new(code: 'provider_unavailable', status: 'unmet', message: agent_payment_error_message(e))]
    end

    # {#test_agent_payment} answered as +failed+ when the provider raises,
    # in its own words for a refusal.
    #
    # @return [Spree::AgentPayments::TestPayment]
    def checked_test_agent_payment
      test_agent_payment
    rescue StandardError => e
      Spree::AgentPayments::TestPayment.new(status: 'failed', message: agent_payment_error_message(e))
    end

    # Creates a payment session via the provider.
    # Override in gateway subclasses to implement provider-specific session creation.
    #
    # Core passes +save_for_unattended_payments: true+ only to a method that
    # answers {#unattended_payments_supported?}, when the source the buyer pays
    # with will be charged again with no buyer present. The gateway then saves
    # the source, without letting the buyer opt out, under the provider's
    # model for such charges. Other gateways never receive the keyword.
    #
    # Likewise +attach_customer_profile: false+ only reaches a method that
    # answers {#payment_sessions_without_customer_profile_supported?}.
    def create_payment_session(order:, amount: nil, external_data: {}, save_for_unattended_payments: false)
      raise ::NotImplementedError, 'You must implement create_payment_session method for this gateway.'
    end

    # Updates an existing payment session via the provider.
    # Override in gateway subclasses to implement provider-specific session updates.
    def update_payment_session(payment_session:, amount: nil, external_data: {})
      raise ::NotImplementedError, 'You must implement update_payment_session method for this gateway.'
    end

    # Completes a payment session via the provider.
    # Override in gateway subclasses to implement provider-specific session completion.
    #
    # Responsibilities:
    # - Verify payment status with the provider
    # - Create/update the Spree::Payment record
    # - Patch order data from provider (e.g. wallet billing address)
    # - Transition payment session to completed/failed
    #
    # Must NOT complete the order — that is handled by Carts::Complete
    # (called by the frontend or by the webhook handler).
    def complete_payment_session(payment_session:, params: {})
      raise ::NotImplementedError, 'You must implement complete_payment_session method for this gateway.'
    end

    # Cancels a session nobody is going to complete, so the provider can no
    # longer take money against it. Called for the sessions left pending when
    # an order is placed. The default leaves the session untouched: a
    # gateway that cannot cancel at the provider must not report as canceled
    # a session that can still be paid. Adyen is the one exception: it cancels
    # locally, which is a real cancel only for a session never made payable.
    #
    # Raise Spree::Core::GatewayError only for a refusal, such as a session
    # that was already paid. A timeout, a rate limit, an outage, or rejected
    # credentials is raised as itself. Callers that treat those as a refusal
    # leave a session the buyer can still pay.
    #
    # @param payment_session [Spree::PaymentSession]
    # @return [Boolean] whether the session was canceled
    # @raise [Spree::Core::GatewayError] when the provider refuses, e.g. the
    #   session has already been paid
    def cancel_payment_session(payment_session:)
      false
    end

    # Called after a customer's saved card is removed from Spree. Override it
    # where the provider keeps saved cards of its own and offers them to the
    # buyer, so a removed card stops appearing and cannot be charged. The
    # default does nothing.
    #
    # Called from a job, which retries whatever this raises.
    #
    # @param source [Spree::CreditCard] the removed card
    # @return [void]
    def remove_payment_source(source); end

    # Parses an incoming webhook payload from the payment provider.
    # Override in gateway subclasses to implement provider-specific webhook parsing.
    #
    # @param raw_body [String] the raw request body
    # @param headers [Hash] the request headers
    # @return [Hash, nil] normalized result or nil for unsupported events.
    #   A session outcome:
    #   { action: :captured/:authorized/:failed/:canceled/:refused,
    #     payment_session: <Spree::PaymentSession>,
    #     metadata: {} }
    #   metadata also carries what the provider took ('amount', 'currency')
    #   and its id for the charge or capture ('reference'), see
    #   Spree::PaymentSession::PROVIDER_KEYS. Settlement checks the first two;
    #   a failure names the payment it fails by the third.
    #   +:failed+ fails the session and records the declined attempt as a
    #   failed payment, kept under its 'reference' as the payment's
    #   +response_code+; once the session has a payment, such as a bank debit
    #   that fails after checkout accepted it, it fails that payment instead.
    #   +:refused+ fails the session's uncaptured payment when the session's
    #   +refused_payment?+ agrees: a refusal that came after settlement.
    #   Otherwise it keeps the attempt the session's
    #   +refused_attempt_reference+ names as a failed payment, once per
    #   reference, and leaves the session alone. For either, metadata may name
    #   a Spree::PaymentResponse failure kind under 'failure_kind', which the
    #   payment records as +declined+ otherwise, the provider's message
    #   under 'reason', which staff see on the failed payment, and the
    #   provider's own code for it under 'reason_code', shown beside it.
    #   or the outcome of a capture, void or refund the gateway answered
    #   +requested?+ for, naming its record by the reference
    #   {#modification_record} finds it with:
    #   { action: :capture_succeeded/:capture_failed/:void_succeeded/:void_failed/
    #             :refund_succeeded/:refund_failed,
    #     reference: 'the provider reference',
    #     metadata: { 'reason' => ... } }
    #   The record is not looked up here: the outcome can arrive before the
    #   request that writes it has finished, so the job looks it up and waits.
    #   A capture outcome may also name the payment its capture was asked
    #   for (+payment:+) and the amount taken (metadata 'amount'), so a
    #   capture whose answer never reached Spree is still recorded.
    #   A gateway that answers +requested?+ must report those outcomes here.
    #   metadata crosses a background job, so it must be JSON-safe with
    #   string keys; a failure's reason goes under 'reason'.
    # @raise [Spree::PaymentMethod::WebhookSignatureError] if signature is invalid
    # @raise [Spree::PaymentMethod::WebhookSessionPendingError] if the provider should send the event again
    def parse_webhook_event(raw_body, headers)
      raise ::NotImplementedError, 'You must implement parse_webhook_event method for this gateway.'
    end

    # The record a modification outcome settles, or nil while it is not
    # written yet. Reads only this method's payments.
    #
    # The default matches the reference against what core records from a
    # +requested?+ answer: a capture event's or refund's +transaction_id+, and
    # for a void the response code of a payment waiting on it (or already
    # void, for a repeated delivery). Override when the provider names
    # records otherwise.
    #
    # @param action [Symbol] one of the six modification outcomes
    # @param reference [String] the reference from #parse_webhook_event
    # @return [Spree::PaymentCaptureEvent, Spree::Payment, Spree::Refund, nil]
    def modification_record(action, reference)
      own_payments = Spree::Payment.where(payment_method_id: id)

      case action.to_sym
      when :capture_succeeded, :capture_failed
        Spree::PaymentCaptureEvent.where(payment_id: own_payments.select(:id)).find_by(transaction_id: reference)
      when :void_succeeded, :void_failed
        own_payments.where(status: %w[requested void]).find_by(response_code: reference)
      when :refund_succeeded, :refund_failed
        Spree::Refund.where(payment_id: own_payments.select(:id)).find_by(transaction_id: reference)
      end
    end

    # Whether a +:failed+ session outcome waits, like the others, for the
    # checkout request it may race to finish. Answer false when a failed
    # session can still be paid by the buyer's next attempt: waiting then
    # only lets a quick retry complete the session first and drop the
    # decline from Spree's records.
    #
    # @return [Boolean]
    def delay_session_failure_webhooks?
      true
    end

    # Returns the webhook URL for this payment method.
    # @return [String, nil]
    def webhook_url
      return nil unless store

      "#{store.formatted_url_or_custom_domain}/api/v3/webhooks/payments/#{prefixed_id}"
    end

    class WebhookSignatureError < StandardError; end

    # The event is about a payment this method opened whose session cannot be
    # read yet. The provider is asked to send it again.
    class WebhookSessionPendingError < StandardError; end

    # Whether this payment method supports setup sessions (saving payment methods for future use).
    # Override in gateway subclasses that support tokenization without a payment.
    def setup_session_supported?
      false
    end

    # The class used for payment setup sessions with this payment method.
    # Override in gateway subclasses to provide a provider-specific session class.
    def payment_setup_session_class
      nil
    end

    # Creates a payment setup session via the provider for saving a payment method.
    # Override in gateway subclasses to implement provider-specific setup session creation.
    def create_payment_setup_session(customer:, external_data: {})
      raise ::NotImplementedError, "#{self.class.name} does not implement #create_payment_setup_session"
    end

    # Completes a payment setup session via the provider.
    # Override in gateway subclasses to implement provider-specific setup session completion.
    def complete_payment_setup_session(setup_session:, params: {})
      raise ::NotImplementedError, "#{self.class.name} does not implement #complete_payment_setup_session"
    end

    def method_type
      type.demodulize.downcase
    end

    def default_name
      self.class.name.demodulize.titleize.gsub(/Gateway/, '').strip
    end

    def payment_icon_name
      type.demodulize.gsub(/(^Spree::Gateway::|Gateway$)/, '').downcase.gsub(/\s+/, '').strip
    end

    def self.find_with_destroyed(*args)
      unscoped { find(*args) }
    end

    def confirmation_required?
      false
    end

    def payment_profiles_supported?
      false
    end

    # Stores a payment's source at the provider. Nothing to do by default: a
    # provider that takes payments through a session saves the source there.
    def create_profile(_payment); end

    def source_required?
      true
    end

    def session_required?
      false
    end

    def show_in_admin?
      true
    end

    # Custom gateways should redefine this method. See Gateway implementation
    # as an example
    def reusable_sources(_order)
      []
    end

    # The method's own choice when it has one, otherwise the store's. A legacy
    # auto_capture of true is still honored for installs that set it before
    # capture_method existed and have not run the migration task.
    #
    # auto_capture false is NOT read as manual: it only ever recorded "not at
    # checkout" and could not distinguish dispatch from staff collection, so
    # the store decides — the same rows the migration deliberately leaves
    # empty. Reading it as manual would exclude those payments from dispatch
    # capture while still letting the goods go out.
    #
    # @return [String] one of Spree::CaptureMethod::CAPTURE_METHODS
    def resolved_capture_method
      return capture_method if capture_method.present?
      return 'checkout' if auto_capture

      store_preference(:capture_method).presence || Spree::CaptureMethod::DEFAULT_CAPTURE_METHOD
    end

    # @deprecated Use #capture_at_checkout?; removed in 6.3. Deliberately does
    #   not warn — it runs on every payment and would flood the logs.
    def auto_capture?
      capture_at_checkout?
    end

    def supports?(_source)
      true
    end

    # Settles a payment for a canceled order. A gateway releases what it never
    # drew on; what it does with money already taken depends on `refund:`,
    # which is false when the operator asked to keep it — an adapter that
    # cannot void a captured charge must then leave it alone rather than
    # refunding anyway.
    #
    # @param _response [String] the gateway's authorization for the payment
    # @param _payment [Spree::Payment, nil]
    # @param refund [Boolean] whether money already captured may be returned
    def cancel(_response, _payment = nil, refund: true)
      raise ::NotImplementedError, 'You must implement cancel method for this payment method.'
    end

    # Whether #cancel voids the payment. A gateway that cannot void a
    # captured charge refunds it through Refunds::Create instead, or leaves it
    # standing when `refund:` is false, so the payment stays completed with
    # any refund recorded against it.
    #
    # @param payment [Spree::Payment]
    def cancel_voids?(payment)
      can_void?(payment)
    end

    # Whether the payment can be voided in its current state. Gateways that
    # cannot void a captured payment override this.
    # @param _payment [Spree::Payment]
    def can_void?(_payment)
      true
    end

    # Whether the payment can be captured in its current state.
    # @param _payment [Spree::Payment]
    def can_capture?(_payment)
      true
    end

    def store_credit?
      self.class == Spree::PaymentMethod::StoreCredit
    end

    # Custom PaymentMethod/Gateway can redefine this method to check method
    # availability for concrete order.
    def available_for_order?(order)
      !order.covered_by_store_credit?
    end

    # Storefront checkout eligibility: the gateway's own hook and every active
    # rule. Back-office payments check {#available_for_order?} only.
    #
    # @param purchase [Spree::Cart, Spree::Order]
    # @return [Boolean]
    def eligible_for_order?(purchase)
      available_for_order?(purchase) && rules_pass?(purchase)
    end

    # Whether every rule passes, without the gateway's own hook.
    #
    # @param purchase [Spree::Cart, Spree::Order]
    # @return [Boolean]
    def rules_pass?(purchase)
      payment_method_rules.all? { |rule| rule.eligible?(purchase) }
    end

    # Flat-payload writer for `rules`, so one PATCH saves the method and its
    # conditions together. See
    # {Spree::TypedAssociations#assign_typed_association}.
    def rules=(rows)
      assign_typed_association(:payment_method_rules, rows)
    end

    def available_for_store?(store)
      return true if store.blank?

      store_id == store.id
    end

    def public_preferences
      public_preference_keys.index_with { |key| get_preference(key) }
    end

    # @deprecated Use {#storefront_visible?}; removed in 6.3.
    def available_on_front_end?
      Spree::Deprecation.warn(
        'Spree::PaymentMethod#available_on_front_end? is deprecated and will be removed in Spree 6.3. Use #storefront_visible? instead.'
      )
      storefront_visible?
    end

    # @deprecated Use {#storefront_visible}; removed in 6.3.
    def display_on
      Spree::Deprecation.warn('Spree::PaymentMethod#display_on is deprecated and will be removed in Spree 6.3. Use #storefront_visible instead.')
      storefront_visible? ? 'both' : 'back_end'
    end

    # @deprecated Use {#storefront_visible=}; removed in 6.3.
    def display_on=(value)
      Spree::Deprecation.warn('Spree::PaymentMethod#display_on= is deprecated and will be removed in Spree 6.3. Use #storefront_visible= instead.')
      self.storefront_visible = value.to_s != 'back_end'
    end


    # The amount in the form this payment method's gateway calls take.
    #
    # @param amount [BigDecimal] in the currency's own units ("19.99")
    # @param currency [String]
    # @return [Spree::Money, Integer] a Spree::Money for methods that accept
    #   money amounts, otherwise hundredths of the currency (deprecated)
    def gateway_amount(amount, currency)
      return Spree::Money.new(amount, currency: currency) if accepts_money_amounts

      warn_about_hundredths
      hundredths = Spree::Money::Rounding.to_hundredths(amount)
      # A hundredth is the smallest amount these gateways can be sent; zero
      # reads as "the whole amount" to many of them.
      if hundredths.zero? && !amount.zero?
        raise Spree::Core::GatewayError, "#{self.class.name} cannot take an amount below a hundredth of #{currency}"
      end

      hundredths
    end

    protected

    def public_preference_keys
      []
    end

    def apply_pending_rules
      flush_pending_typed_association(:payment_method_rules)
    end

    def set_name
      self.name ||= default_name
    end

    # Only turning it on is checked, so a requirement that lapses later never
    # blocks saving anything else on the method.
    def enabling_agent_payments?
      return false unless agent_payments_enabled?
      return true if new_record?

      agent_payments_switch_assigned? && !@stored_agent_payments_enabled
    end

    def preferences_to_merge?
      will_save_change_to_preferences? || will_save_change_to_secret_preferences? || agent_payments_switch_assigned?
    end

    def agent_payments_switch_assigned?
      return true if @agent_payments_switch_assigned
      return @preference_merges[:preferences][:changes].key?('agent_payments_enabled') if @preference_merges

      preferred_agent_payments_enabled_changed?
    end

    # The switch shares the preferences column with the provider's settings,
    # and each preferences column is written whole. So an update reads the
    # stored row, locked until the save commits, and lays over each column
    # only the keys this copy changed, and a switch it set even to the value
    # it loaded: a stale copy never undoes another save, and the requirements
    # are checked on the settings and credentials the save writes. Secrets are
    # moved to their own column first, so the plain column never merges one.
    #
    # The caller's changes are kept apart from what a merge took from the
    # stored row, so validating twice never reads a stored value as one.
    def merge_preferences_into_stored
      move_secret_preferences
      secrets = self.class.secret_preference_names.map(&:to_s)
      stored_plain, stored_secret = self.class.lock.where(id: id).pick(:preferences, :secret_preferences)
      stored = preference_columns_with_legacy_secrets(stored_plain, stored_secret, secrets)
      loaded_columns = preference_columns_with_legacy_secrets(preferences_in_database, secret_preferences_in_database, secrets)
      @preference_merges ||= {}

      stored.each do |column, stored_values|
        loaded = loaded_columns[column]
        merge = @preference_merges[column] ||= { changes: {}, removed: [] }
        base = merge[:baseline] || loaded
        current = public_send(column).to_h.stringify_keys
        changed = current.reject { |key, value| base.key?(key) && base[key] == value }
        removed = base.keys - current.keys
        merge[:changes] = merge[:changes].except(*removed).merge(changed)
        merge[:removed] = (merge[:removed] | removed) - changed.keys
        merge[:changes]['agent_payments_enabled'] = agent_payments_enabled? if column == :preferences && @agent_payments_switch_assigned

        merged = default_preferences_read_as_loaded(loaded, stored_values, column).merge(stored_values)
        merged = merged.except(*merge[:removed]).merge(merge[:changes])
        merge[:baseline] = merged.deep_dup
        next if column == :secret_preferences && merged.empty? && public_send(column).nil?

        public_send(:"#{column}=", merged.with_indifferent_access)
        attribute_will_change!(column.to_s)
      end

      @stored_agent_payments_enabled = ActiveModel::Type::Boolean.new.cast(stored[:preferences]['agent_payments_enabled']) || false
    end

    # Both columns as the secrets move would leave them: a legacy secret still
    # in the plain column counts as one already in the secret column, so
    # moving it is never read as the caller assigning it.
    def preference_columns_with_legacy_secrets(plain, secret, secrets)
      plain = plain.to_h.stringify_keys
      { preferences: plain.except(*secrets), secret_preferences: secret.to_h.stringify_keys.merge(plain.slice(*secrets)) }
    end

    # Of what this copy loaded and the row does not hold, the defaults filled
    # in on read, never a key another save removed.
    def default_preferences_read_as_loaded(loaded, stored_values, column)
      return {} unless column == :preferences

      defaults = default_preferences.stringify_keys
      loaded.select { |key, value| !stored_values.key?(key) && defaults.key?(key) && defaults[key] == value }
    end

    def forget_merged_preferences
      @agent_payments_switch_assigned = false
      @preference_merges = nil
    end

    public

    # A reload discards what this copy was asked to change.
    def reload(*)
      forget_merged_preferences
      super
    end

    protected

    def agent_payment_error_message(error)
      return error.message if error.is_a?(Spree::Core::GatewayError)

      Rails.error.report(error, source: 'spree.agent_payments')
      I18n.t('spree.agent_payments.provider_unavailable')
    end

    def agent_payments_can_be_enabled
      return errors.add(:agent_payments_enabled, :agent_payments_unsupported) unless agent_payments_supported?

      unmet = checked_agent_payment_requirements.select(&:blocking?)
      return if unmet.empty?

      errors.add(:agent_payments_enabled, :agent_payment_requirements_unmet, requirements: unmet.map(&:message).to_sentence)
    end

    def warn_about_hundredths
      return if self.class.instance_variable_get(:@warned_about_hundredths)

      self.class.instance_variable_set(:@warned_about_hundredths, true)
      Spree::Deprecation.warn(
        "#{self.class.name} receives amounts as an integer in hundredths, which is wrong for currencies " \
        'without two decimals. Set `self.accepts_money_amounts = true` and take a Spree::Money ' \
        '(amount and currency); hundredths are removed in Spree 6.5.'
      )
    end
  end
end
