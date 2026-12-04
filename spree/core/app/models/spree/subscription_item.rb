module Spree
  # One variant on a subscription. `price` is locked when the customer
  # subscribes and is what every renewal charges, until
  # `Spree::Subscriptions::Reprice` changes it (docs/plans/6.2-subscriptions.md).
  class SubscriptionItem < Spree.base_class
    has_prefix_id :subitem

    extend Spree::DisplayMoney

    money_methods :price

    belongs_to :subscription, class_name: 'Spree::Subscription', inverse_of: :items
    belongs_to :variant, -> { with_deleted }, class_name: 'Spree::Variant', inverse_of: false
    belongs_to :origin_line_item, class_name: 'Spree::LineItem', optional: true, inverse_of: :originated_subscription_items

    has_many :line_items, class_name: 'Spree::LineItem', inverse_of: :subscription_item, dependent: :nullify
    has_many :digital_links, class_name: 'Spree::DigitalLink', inverse_of: :subscription_item, dependent: :nullify

    validates :quantity, numericality: { only_integer: true, greater_than: 0 }
    validates :price, numericality: { greater_than_or_equal_to: 0 }
    validates :currency, presence: true
    validate :matches_subscription,
             if: -> { will_save_change_to_variant_id? || will_save_change_to_currency? || will_save_change_to_subscription_id? }

    private

    def matches_subscription
      return if subscription.nil?

      errors.add(:currency, :invalid) if currency.present? && currency != subscription.currency
      errors.add(:variant, :invalid) if variant.present? && variant.product&.store_id != subscription.store_id
    end
  end
end
