module Spree
  module CollectionRules
    # A rule that reads a product's prices in one currency: its `currency`
    # preference, or the store's default when blank.
    module PricedInCurrency
      extend ActiveSupport::Concern

      included do
        reads :prices

        preference :currency, :string

        validate :currency_must_be_supported, if: -> { collection && preferred_currency.present? }
      end

      # @return [String]
      def rule_currency
        preferred_currency.presence&.upcase || store.default_currency
      end

      private

      def currency_must_be_supported
        errors.add(:preferences, :invalid) unless store.supported_currencies_list.map(&:iso_code).include?(rule_currency)
      end
    end
  end
end
