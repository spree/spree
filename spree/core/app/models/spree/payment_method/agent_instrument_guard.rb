module Spree
  class PaymentMethod
    # Refuses an agent's instrument on every payment session call to a method
    # that does not offer its handler, whoever the caller: any Store API client
    # can send +external_data+. Prepended to every subclass, like
    # {SessionInstrumentation}, so a provider's override cannot skip it.
    module AgentInstrumentGuard
      # An agent's credential pays once, for one seller, so it never opens a
      # session whose source is saved or whose purchase would be divided. The
      # charge is made in this call, so an amount the purchase does not owe is
      # refused here rather than returned once taken.
      def create_payment_session(*args, external_data: {}, **kwargs, &block)
        raise Spree::AgentPayments::InstrumentNotAccepted unless agent_instrument_allowed?(external_data)

        if agent_instrument_in?(external_data)
          order = kwargs[:order]
          if kwargs[:save_for_unattended_payments] || !order.agent_payable?
            raise Spree::AgentPayments::InstrumentNotAccepted, I18n.t('spree.agent_payments.purchase_not_payable')
          end

          amount = kwargs[:amount].presence || order.total_minus_store_credits
          if amount.to_d > Spree::PaymentSession.amount_still_owed(order)
            raise Spree::AgentPayments::InstrumentNotAccepted, I18n.t('spree.agent_payments.amount_exceeds_owed')
          end
        end

        super
      end

      def update_payment_session(*args, external_data: {}, **kwargs, &block)
        raise Spree::AgentPayments::InstrumentNotAccepted unless agent_instrument_allowed?(external_data)

        super
      end

      def complete_payment_session(*args, params: {}, **kwargs, &block)
        external_data = params[:external_data] || params['external_data'] if params.respond_to?(:key?)
        raise Spree::AgentPayments::InstrumentNotAccepted unless agent_instrument_allowed?(external_data)

        super
      end

      private

      def agent_instrument_in?(external_data)
        external_data.respond_to?(:key?) && (external_data.key?(:agent_instrument) || external_data.key?('agent_instrument'))
      end
    end
  end
end
