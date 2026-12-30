module Spree
  module AgentPayments
    # Raised when a payment session is given an agent's instrument its payment
    # method does not offer a handler for.
    class InstrumentNotAccepted < StandardError
      def initialize(message = I18n.t('spree.agent_payments.instrument_not_accepted'))
        super
      end
    end
  end
end
