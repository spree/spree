module Spree
  # One step of what a buyer pays for a variant as the line grows: from this
  # quantity up, each unit costs this amount. Resolved for a buyer, never
  # stored (docs/plans/6.0-volume-pricing.md).
  class PriceBreak
    include ActiveModel::Model
    include ActiveModel::Attributes

    attribute :min_quantity, :integer
    attribute :amount, :decimal
    attribute :currency, :string

    # The steps for the context's buyer, smallest quantity first. Every amount
    # is the price the cart charges for a line of that quantity, so a step can
    # cost more than the one before it when a list stops applying above some
    # quantity.
    #
    # @param context [Spree::Pricing::Context] its own quantity is ignored
    # @return [Array<Spree::PriceBreak>]
    def self.for_context(context)
      quantities = Spree::Pricing::PriceResolution.break_quantities(context.with_quantity(nil)).uniq.sort.select { |quantity| quantity > 1 }
      return [] if quantities.empty?

      unit_price, *prices = [1, *quantities].map { |quantity| context.variant.price_for(context.with_quantity(quantity)) }
      # A provider that failed part way would leave a ladder with a missing
      # step, or one that mixes its prices with Spree's.
      return [] if [unit_price, *prices].any? { |price| price.nil? || price.provider_unavailable }

      # A step cannot say that the price ends above some quantity, so the one
      # before it would promise an amount the cart refuses.
      return [] if [unit_price, *prices].drop_while { |price| price.amount.nil? }.any? { |price| price.amount.nil? }

      previous_amount = unit_price.amount
      quantities.zip(prices).filter_map do |quantity, price|
        next if price.amount == previous_amount

        previous_amount = price.amount
        new(min_quantity: quantity, amount: price.amount, currency: price.currency)
      end
    end
  end
end
