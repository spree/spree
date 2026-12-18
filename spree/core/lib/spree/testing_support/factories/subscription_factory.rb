FactoryBot.define do
  factory :subscription, class: Spree::Subscription do
    store { Spree::Store.default || create(:store) }
    customer
    subscription_plan { create(:subscription_plan, store: store) }
    currency { store.default_market&.currency || 'USD' }
    interval_unit { subscription_plan.interval_unit }
    interval_count { subscription_plan.interval_count }
    lead_days { subscription_plan.lead_days }
    anchored_at { Time.current.beginning_of_hour }
    current_period_start { anchored_at }
    current_period_end { anchored_at + 1.month }
    next_renewal_at { current_period_end }
    ship_address { create(:address) }
    bill_address { ship_address }
  end

  factory :subscription_item, class: Spree::SubscriptionItem do
    subscription
    variant { create(:product, store: subscription.store).default_variant }
    price { BigDecimal('10.00') }
    currency { subscription.currency }
  end

  factory :subscription_cycle, class: Spree::SubscriptionCycle do
    subscription
    sequence(:sequence) { |n| n + 1 }
    period_start { subscription.current_period_end }
    period_end { period_start + 1.month }
    scheduled_at { period_start }
  end
end
