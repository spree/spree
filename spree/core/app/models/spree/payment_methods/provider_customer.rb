module Spree
  module PaymentMethods
    # A customer stored at a payment provider, with the cards saved to them.
    # What `Spree::PaymentMethod#link_saved_cards` yields.
    class ProviderCustomer
      include ActiveModel::Model
      include ActiveModel::Attributes

      # The provider's id for the customer, stored as the gateway customer's `profile_id`.
      attribute :profile_id, :string
      attribute :email, :string
      # When the provider created the customer. Without it, only a Spree
      # account that has no password yet can receive the customer's cards.
      attribute :created_at, :datetime
      # The provider's id for the customer's default card, if they have one.
      attribute :default_payment_profile_id, :string
      # @return [Array<Spree::PaymentMethods::ProviderCard>]
      attribute :cards, default: -> { [] }

      validates :profile_id, presence: true
    end
  end
end
