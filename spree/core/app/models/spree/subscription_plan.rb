module Spree
  # How often a product can be bought on repeat and, through the price list
  # it owns, at what price (docs/plans/6.2-subscriptions.md).
  #
  # Subscriptions copy the cadence at signup, so editing a plan never changes
  # an existing subscription. Soft-deleted for the same reason: a subscription
  # still names the plan it was bought on.
  class SubscriptionPlan < Spree.base_class
    has_prefix_id :splan

    acts_as_paranoid

    include Spree::SingleStoreResource
    include Spree::HasListPosition
    include Spree::SubscriptionCadence
    include Spree::Metadata

    acts_as_list scope: :store_id

    belongs_to :store, class_name: 'Spree::Store', inverse_of: :subscription_plans

    has_many :subscription_plan_products, class_name: 'Spree::SubscriptionPlanProduct',
                                          inverse_of: :subscription_plan, dependent: :delete_all
    has_many :products, through: :subscription_plan_products, class_name: 'Spree::Product'
    has_many :subscriptions, class_name: 'Spree::Subscription', inverse_of: :subscription_plan, dependent: nil

    validates :name, presence: true

    scope :active, -> { where(active: true) }
  end
end
