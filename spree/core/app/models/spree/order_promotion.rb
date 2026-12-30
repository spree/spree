module Spree
  class OrderPromotion < Spree.base_class
    has_prefix_id :discount

    # Owner — exactly one (cart during checkout, copied to the order at
    # completion)
    belongs_to :order, class_name: 'Spree::Order', optional: true, inverse_of: :order_promotions
    belongs_to :cart, class_name: 'Spree::Cart', optional: true, inverse_of: :order_promotions
    belongs_to :promotion, class_name: 'Spree::Promotion'

    delegate :name, :description, :code, to: :promotion, allow_nil: true
    delegate :currency, to: :owner

    validates :order, uniqueness: { scope: :promotion }, allow_nil: true
    validates :cart, uniqueness: { scope: :promotion }, allow_nil: true
    validate :exactly_one_owner

    extend Spree::DisplayMoney
    money_methods :amount

    # @return [Spree::Cart, Spree::Order, nil]
    def owner
      order || cart
    end

    # Bridge for legacy callers assigning +current_order+ (now a Spree::Cart)
    # to the order association — routes carts to the cart FK instead.
    def order=(record)
      if record.is_a?(Spree::Cart)
        self.cart = record
        super(nil)
      else
        super
      end
    end

    def amount
      return BigDecimal(0) if promotion.nil?

      action_ids = promotion.actions.map(&:id)
      # A purchase read for rendering loads its discounts once for all its
      # promotions; anywhere else the rows may have changed since they loaded.
      if owner.try(:lazy_preload_context)
        owner.discounts.select { |discount| discount.promotion? && action_ids.include?(discount.promotion_action_id) }.sum(BigDecimal(0), &:amount)
      else
        owner.discounts.promotion.where(promotion_action_id: action_ids).sum(:amount)
      end
    end

    private

    def exactly_one_owner
      errors.add(:base, :exactly_one_of_cart_or_order, message: I18n.t('spree.errors.messages.exactly_one_of_cart_or_order')) unless [order, cart].compact.one?
    end
  end
end
