module Spree
  module PaymentMethods
    # A card stored at a payment provider, as the provider describes it. Never
    # persisted: saved-card linking turns it into a Spree::CreditCard. Holds
    # provider ids and display details only, never a card number or
    # verification code (docs/plans/6.2-csv-import-presets-and-order-import.md).
    class ProviderCard
      include ActiveModel::Model
      include ActiveModel::Attributes

      # The provider's id for the card, stored as `gateway_payment_profile_id`.
      attribute :payment_profile_id, :string
      # The provider's id for the customer the card belongs to.
      attribute :customer_profile_id, :string
      # The email the provider holds for that customer, when it holds one.
      attribute :customer_email, :string
      # When the provider created that customer.
      attribute :customer_created_at, :datetime
      attribute :brand, :string
      attribute :last_digits, :string
      attribute :month, :integer
      attribute :year, :integer
      attribute :name, :string
      # The provider's stable id for the physical card, when it has one.
      attribute :fingerprint, :string

      validates :payment_profile_id, :customer_profile_id, presence: true
    end
  end
end
