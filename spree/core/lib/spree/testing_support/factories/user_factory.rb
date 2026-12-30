FactoryBot.define do
  factory :customer, aliases: [:user], class: Spree.customer_class do
    store                 { Spree::Current.store || Spree::Store.find_by(default: true) || association(:store) }
    email                 { generate(:random_email) }
    password              { 'secret123' }
    password_confirmation { password }

    first_name { FFaker::Name.first_name }
    last_name  { FFaker::Name.last_name }

    factory :customer_with_addresses, aliases: [:user_with_addresses, :user_with_addreses] do
      after(:create) do |customer|
        ship_address = create(:address, customer: customer)
        bill_address = create(:address, customer: customer)
        customer.update_columns(ship_address_id: ship_address.id, bill_address_id: bill_address.id)
      end
    end
  end

  factory :admin_user, class: Spree.admin_user_class do
    email                 { generate(:random_email) }
    password              { 'secret123' }
    password_confirmation { password }
    first_name { FFaker::Name.first_name }
    last_name  { FFaker::Name.last_name }

    transient do
      without_admin_role { false }
    end

    trait :without_admin_role do
      without_admin_role { true }
    end

    after(:create) do |user, evaluator|
      unless evaluator.without_admin_role
        admin_role = Spree::Role.default_admin_role
        create(:role_user, user: user, role: admin_role) unless user.has_spree_role?(admin_role.name)
      end
    end
  end
end
