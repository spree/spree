module Spree
  class PaymentMethod::StoreCredit < ::Spree::PaymentMethod
    self.accepts_money_amounts = true

    def payment_source_class
      ::Spree::StoreCredit
    end

    def method_type
      'store_credit'
    end

    def description_partial_name
      'store_credit'
    end

    def can_capture?(payment)
      ['checkout', 'pending'].include?(payment.status)
    end

    # Mirrors Spree::StoreCredit#can_void?: a checkout payment can still be
    # voided while its order is incomplete.
    def can_void?(payment)
      payment.pending? || (payment.checkout? && !payment.order&.completed?)
    end

    def authorize(money, store_credit, gateway_options = {})
      if store_credit.nil?
        Spree::PaymentResponse.new(false, I18n.t('spree.store_credit_payment_method.unable_to_find'), {}, {})
      else
        action = lambda do |store_credit|
          store_credit.authorize(
            money.to_d,
            gateway_options[:currency],
            action_originator: gateway_options[:originator]
          )
        end
        handle_action_call(store_credit, action, :authorize)
      end
    end

    def capture(money, auth_code, gateway_options = {})
      action = lambda do |store_credit|
        store_credit.capture(
          money.to_d,
          auth_code,
          gateway_options[:currency],
          action_originator: gateway_options[:originator]
        )
      end
      handle_action(action, :capture, auth_code)
    end

    def purchase(money, store_credit, gateway_options = {})
      eligible_events = store_credit.store_credit_events.where(
        amount: money.to_d,
        action: Spree::StoreCredit::ELIGIBLE_ACTION
      )
      # A payment removed from the cart leaves an untaken eligibility for the
      # same credit and amount. Taking it would capture under a code another
      # payment of the order already holds, so the payment's own code wins.
      response_code = store_credit.payments.find_by_prefix_id(gateway_options[:payment_prefixed_id])&.response_code
      eligible_events = eligible_events.where(authorization_code: response_code) if response_code.present?
      # Without the payment's own code to go by (no response code, or options
      # that do not name the payment), a removed payment's code is still
      # never taken.
      removed_codes = store_credit.payments.where(status: 'invalid').where.not(response_code: nil).select(:response_code)
      eligible_events = eligible_events.where.not(authorization_code: removed_codes)
      event = eligible_events.detect do |eligible_event|
        store_credit.store_credit_events.where(authorization_code: eligible_event.authorization_code).
          where.not(action: Spree::StoreCredit::ELIGIBLE_ACTION).empty?
      end

      if event.blank?
        Spree::PaymentResponse.new(false, I18n.t('spree.store_credit_payment_method.unable_to_find'), {}, {})
      else
        capture(money, event.authorization_code, gateway_options)
      end
    end

    def void(auth_code, gateway_options = {})
      action = lambda do |store_credit|
        store_credit.void(auth_code, action_originator: gateway_options[:originator])
      end
      handle_action(action, :void, auth_code)
    end

    def credit(money, auth_code, gateway_options)
      action = lambda do |store_credit|
        currency = gateway_options[:currency] || store_credit.currency
        originator = gateway_options[:originator]

        store_credit.credit(money.to_d, auth_code, currency, action_originator: originator)
      end

      handle_action(action, :credit, auth_code)
    end

    # Cancelling gives the credit back, so the payment is void even when it
    # was captured.
    def cancel_voids?(_payment)
      true
    end

    # Credit goes back to the customer's balance rather than a card, so this
    # is a release rather than a refund and `refund:` does not apply.
    def cancel(auth_code, payment = nil, **)
      store_credit = original_store_credit(auth_code)
      return cancel_without_store_credit(auth_code, payment) if store_credit.nil?

      action = lambda do |store_credit|
        # A capture for less than was authorized leaves the rest held, and a
        # refund may have given part or all of the capture back already.
        store_credit.release_uncaptured(auth_code)
        creditable = store_credit.creditable_amount(auth_code)
        !creditable.positive? || store_credit.credit(creditable, auth_code, store_credit.currency)
      end
      handle_action_call(store_credit, action, :cancel, auth_code)
    end

    def source_required?
      true
    end

    def available_for_order?(order)
      order.gift_card.present? || order.could_use_store_credit?
    end

    private

    # The store credit an authorization code was issued against. A credit to a
    # new allocation records its event under the same code, so it is skipped:
    # that allocation holds the refund, not the capture.
    def original_store_credit(auth_code)
      StoreCreditEvent.where(authorization_code: auth_code).
        where.not(action: Spree::StoreCredit::CREDIT_ACTION).
        order(:id).first&.store_credit
    end

    # A payment with no store credit record behind its code has nothing to
    # give back. Raising would stop an order cancellation halfway, after the
    # order was already marked canceled, so the payment is voided and the
    # missing record is reported for staff to settle by hand.
    def cancel_without_store_credit(auth_code, payment)
      Rails.error.report(
        Spree::Core::GatewayError.new(
          I18n.t('spree.store_credit_payment_method.unable_to_find_for_action', auth_code: auth_code, action: :cancel)
        ),
        handled: true,
        context: { payment_id: payment&.id },
        source: 'spree.core'
      )
      Spree::PaymentResponse.new(true, I18n.t('spree.store_credit_payment_method.successful_action', action: :cancel), {}, {})
    end

    def handle_action_call(store_credit, action, action_name, auth_code = nil)
      store_credit.with_lock do
        if response = action.call(store_credit)
          # note that we only need to return the auth code on an 'auth', but it's innocuous to always return
          Spree::PaymentResponse.new(
            true,
            I18n.t('spree.store_credit_payment_method.successful_action', action: action_name),
            {},
            authorization: auth_code || response
          )
        else
          Spree::PaymentResponse.new(false, store_credit.errors.full_messages.to_sentence, {}, {})
        end
      end
    end

    def handle_action(action, action_name, auth_code)
      store_credit = original_store_credit(auth_code)

      if store_credit.nil?
        Spree::PaymentResponse.new(
          false,
          I18n.t('spree.store_credit_payment_method.unable_to_find_for_action', auth_code: auth_code, action: action_name),
          {},
          {}
        )
      else
        handle_action_call(store_credit, action, action_name, auth_code)
      end
    end
  end
end
