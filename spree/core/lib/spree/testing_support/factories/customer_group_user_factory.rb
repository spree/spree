FactoryBot.define do
  factory :customer_group_user, class: Spree::CustomerGroupUser do
    customer_group
    customer { association(:customer, store: customer_group.store) }
  end
end
