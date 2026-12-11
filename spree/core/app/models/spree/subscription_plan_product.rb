module Spree
  # A product offered on a subscription plan, and whether it can still be
  # bought once without one.
  class SubscriptionPlanProduct < Spree.base_class
    has_prefix_id :splanprod

    belongs_to :subscription_plan, class_name: 'Spree::SubscriptionPlan', inverse_of: :subscription_plan_products
    belongs_to :product, class_name: 'Spree::Product', inverse_of: :subscription_plan_products

    validates :product_id, uniqueness: { scope: spree_base_uniqueness_scope + [:subscription_plan_id] }
    validate :product_belongs_to_plan_store

    private

    def product_belongs_to_plan_store
      return if subscription_plan.nil? || product.nil?
      return if product.store_id == subscription_plan.store_id

      errors.add(:product, :invalid)
    end
  end
end
