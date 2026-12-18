FactoryBot.define do
  factory :stripe_tax_integration, class: 'SpreeStripeTax::Integration' do
    store { Spree::Store.default || create(:store) }
    active { false }
    preferred_restricted_key { 'rk_test_stripe_tax' }

    trait :active do
      active { true }

      after(:build) do |integration|
        integration.define_singleton_method(:can_connect?) { true }
      end
    end
  end
end
