module Spree
  class PaymentMethod
    # Refuses an agent's instrument on every payment session call to a method
    # that does not offer its handler, whoever the caller: any Store API client
    # can send +external_data+. Prepended to every subclass, like
    # {SessionInstrumentation}, so a provider's override cannot skip it.
    module AgentInstrumentGuard
      # An agent's credential pays once, for one seller, so it never opens a
      # session whose source is saved or whose purchase would be divided.
      def create_payment_session(*args, external_data: {}, **kwargs, &block)
        raise Spree::AgentPayments::InstrumentNotAccepted unless agent_instrument_allowed?(external_data)

        if agent_instrument_in?(external_data) && (kwargs[:save_for_unattended_payments] || !kwargs[:order].agent_payable?)
          raise Spree::AgentPayments::InstrumentNotAccepted, I18n.t('spree.agent_payments.purchase_not_payable')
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
