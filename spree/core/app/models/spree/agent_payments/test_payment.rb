module Spree
  module AgentPayments
    # The outcome of {Spree::PaymentMethod#test_agent_payment}: a payment run
    # in the provider's test mode that creates no order.
    class TestPayment
      include ActiveModel::Model
      include ActiveModel::Attributes

      # @return [String] +succeeded+, +failed+ or +unsupported+, when the
      #   method cannot run one now, such as outside its provider's test mode
      attribute :status, :string
      # @return [String, nil] why it failed or is unsupported, in the provider's own words
      attribute :message, :string

      def succeeded?
        status == 'succeeded'
      end

      def unsupported?
        status == 'unsupported'
      end

      # @return [String, nil] the message, for a payment that did not succeed
      def error_message
        message unless succeeded?
      end
    end
  end
end
