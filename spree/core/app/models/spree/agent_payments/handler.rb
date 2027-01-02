module Spree
  module AgentPayments
    # A Universal Commerce Protocol payment handler a payment method offers to
    # shoppers' AI agents. Built by a provider gem in
    # {Spree::PaymentMethod#agent_payment_handlers}. It is published to anyone
    # holding the store's publishable key, so it holds public values only.
    class Handler
      include ActiveModel::Model
      include ActiveModel::Attributes

      # @return [String] the handler's name, such as +com.example.payments+
      attribute :name, :string
      # @return [String] the provider's short name and the payment method's prefixed id
      attribute :id, :string
      attribute :version, :string
      # @return [String] the address of the handler's specification
      attribute :spec, :string
      # @return [String] the address of the JSON Schema of its config
      attribute :schema, :string
      attribute :config, default: -> { {} }
      # @return [Array<Hash>] the instruments the handler accepts, as the
      #   protocol lists them: +type+, and +config+ or +constraints+ when the
      #   provider's schema asks for them, e.g. <tt>{ type: 'card' }</tt>
      attribute :instruments, default: -> { [] }

      validates :name, :id, :version, presence: true

      # The handler id for a payment method, so an instrument's +handler_id+
      # names its payment method without a lookup table.
      #
      # @param provider [String] the provider's short name, such as +stripe+
      # @param payment_method [Spree::PaymentMethod]
      # @return [String] e.g. +stripe_pm_86Rf07xd4z+
      def self.id_for(provider, payment_method)
        "#{provider}_#{payment_method.prefixed_id}"
      end
    end
  end
end
