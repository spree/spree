module Spree
  # The delivery charge a {Spree::Return} gives back for one fulfillment.
  #
  # A consumer who withdraws from a distance sale is owed what they paid for
  # delivery as well as for the goods (Directive 2011/83/EU, Article 13), so a
  # return can refund part or all of what each fulfillment charged. `amount` is
  # what goes back, tax included; the tax inside it is the credit rows the
  # order's tax provider writes, as it does for a return line.
  #
  # Written only by {Spree::Returns::Refund}, which checks that no fulfillment
  # gives back more than the customer paid for it across all of the order's
  # returns.
  class ReturnDeliveryLine < Spree.base_class
    has_prefix_id :rdl

    belongs_to :return, class_name: 'Spree::Return', inverse_of: :delivery_lines
    belongs_to :fulfillment, class_name: 'Spree::Fulfillment'
    has_many :tax_lines, class_name: 'Spree::TaxLine', dependent: :destroy

    validates :amount, numericality: { greater_than_or_equal_to: 0 }
    validates :fulfillment_id, uniqueness: { scope: :return_id }

    delegate :order, :currency, to: :return

    extend Spree::DisplayMoney

    money_methods :amount, :refund_tax_amount

    # What this line refunds, tax included.
    #
    # @return [BigDecimal]
    def refund_amount
      amount
    end
    alias credited_worth refund_amount

    # @return [BigDecimal] the tax inside {#refund_amount}, as the credit rows stand
    def refund_tax_amount
      credited_tax_total
    end

    # @return [BigDecimal]
    def credited_tax_total
      tax_lines.credits.sum(:amount)
    end

    # The sale record whose tax rows this line gives back a share of.
    #
    # @return [Spree::Fulfillment]
    def sale_line
      fulfillment
    end

    # The part of what the customer paid for the fulfillment this line gives
    # back, which is the share of its tax a provider credits.
    #
    # @return [Rational]
    def credited_share
      paid = fulfillment.final_price.to_d
      return 0 unless paid.positive?

      [Rational(amount.to_d) / Rational(paid), 1].min
    end

    # Delivery has no units: a line answers zero so a provider that reads only
    # units credits nothing rather than guessing.
    def credited_quantity
      0
    end

    def line_item
      nil
    end

    # A delivery line always goes through the provider when it is refunded.
    def settles_tax?
      true
    end
  end
end
