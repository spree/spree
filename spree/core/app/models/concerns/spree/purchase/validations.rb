module Spree
  module Purchase
    # Column-level validations shared by Spree::Cart and Spree::Order: the
    # money-column battery and item counts. Email validation stays
    # host-specific (orders require one unless draft; carts validate
    # shape only, with presence enforced by Checkout::Requirements) — as do
    # the order-only status inclusions.
    module Validations
      extend ActiveSupport::Concern

      # The whole digits a decimal(19, 4) money column holds.
      MONEY_THRESHOLD  = 10**15
      MONEY_VALIDATION = {
        presence: true,
        numericality: {
          greater_than: -MONEY_THRESHOLD,
          less_than: MONEY_THRESHOLD,
          allow_blank: true
        }
      }.freeze

      POSITIVE_MONEY_VALIDATION = MONEY_VALIDATION.deep_dup.tap do |validation|
        validation.fetch(:numericality)[:greater_than_or_equal_to] = 0
      end.freeze

      NEGATIVE_MONEY_VALIDATION = MONEY_VALIDATION.deep_dup.tap do |validation|
        validation.fetch(:numericality)[:less_than_or_equal_to] = 0
      end.freeze

      MONEY_COLUMNS = %i[item_total adjustment_total included_tax_total additional_tax_total
                         payment_total delivery_total discount_total fee_total total].freeze

      included do
        validates :total_quantity, presence: true,
                                   numericality: { greater_than_or_equal_to: 0, less_than: 2**31, only_integer: true, allow_blank: true }

        validates :item_total,           POSITIVE_MONEY_VALIDATION
        validates :adjustment_total,     MONEY_VALIDATION
        validates :included_tax_total,   POSITIVE_MONEY_VALIDATION
        validates :additional_tax_total, POSITIVE_MONEY_VALIDATION
        validates :payment_total,        MONEY_VALIDATION
        validates :delivery_total,       MONEY_VALIDATION
        validates :discount_total,       NEGATIVE_MONEY_VALIDATION
        validates :total,                MONEY_VALIDATION
        validate :money_within_currency_decimals
      end

      private

      # A total carries its currency's decimals (three for a dinar), and never
      # fewer than the two every order held before amounts were rounded per
      # currency, so those orders stay valid.
      def money_within_currency_decimals
        places = [Spree::Money::Rounding.precision(currency), 2].max

        MONEY_COLUMNS.each do |column|
          # The value the column stores, already rounded to its scale: a total
          # summed in Ruby can carry float noise past it that is never saved.
          amount = self[column]
          next if amount.nil? || amount.round(places) == amount

          errors.add(column, :too_many_decimals, count: places)
        end
      end
    end
  end
end
