FactoryBot.define do
  factory :subscription_plan, class: Spree::SubscriptionPlan do
    store { Spree::Store.default || create(:store) }
    sequence(:name) { |n| "Monthly #{n}" }
    interval_unit { 'month' }
  end

  factory :subscription_plan_product, class: Spree::SubscriptionPlanProduct do
    subscription_plan
    product { create(:product, store: subscription_plan.store) }
  end
end
