module Spree
  module AgentPayments
    # Something a payment method's provider needs before agents can pay with
    # it, as {Spree::PaymentMethod#agent_payment_requirements} reports it.
    # Only an +unmet+ requirement holds agent payments back. An +optional+
    # one, such as a wallet the merchant may add, never does, and neither
    # does an +unknown+ one, which the provider cannot check.
    class Requirement
      include ActiveModel::Model
      include ActiveModel::Attributes

      STATUSES = %w[met unmet optional unknown].freeze

      # @return [String] a stable code clients translate, such as +profile_missing+
      attribute :code, :string
      attribute :status, :string
      # @return [String] the fallback text for a client with no words for the code
      attribute :message, :string
      # @return [String, nil] where the merchant fixes it
      attribute :url, :string

      # A status a provider misspelled reads as +unmet+, so it never lets
      # the switch turn on and never reaches the wire outside {STATUSES}.
      #
      # @return [String] one of {STATUSES}
      def status
        STATUSES.include?(super) ? super : 'unmet'
      end

      # @return [Boolean] whether it holds agent payments back
      def blocking?
        status == 'unmet'
      end
    end
  end
end
