module Spree
  class PaymentMethod
    # Refuses an agent's instrument on every payment session call to a method
    # that does not offer its handler, whoever the caller: any Store API client
    # can send +external_data+. Prepended to every subclass, like
    # {SessionInstrumentation}, so a provider's override cannot skip it.
    module AgentInstrumentGuard
      def create_payment_session(*args, external_data: {}, **kwargs, &block)
        raise Spree::AgentPayments::InstrumentNotAccepted unless agent_instrument_allowed?(external_data)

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
    end
  end
end
