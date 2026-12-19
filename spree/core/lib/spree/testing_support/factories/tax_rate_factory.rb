FactoryBot.define do
  factory :tax_rate, class: Spree::TaxRate do
    name { "TaxRate - #{rand(999_999)}" }
    country_code { 'US' }
    tax_category { association(:tax_category, store: store || Spree::Current.store) }
    amount { 0.1 }

    # Taxes every country — what a single-market store configures.
    trait :worldwide do
      country_code { nil }
    end
  end
end
