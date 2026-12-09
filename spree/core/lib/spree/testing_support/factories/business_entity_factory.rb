FactoryBot.define do
  # Complete enough to issue every kind of document: a US company, which
  # needs no tax number on its invoices.
  factory :business_entity, class: Spree::BusinessEntity do
    store { Spree::Store.default || association(:store) }
    sequence(:name) { |n| "Acme Trading #{n} GmbH" }
    registration_number { 'HRB 123456' }
    address { association(:address, strategy: :build, first_name: nil, last_name: nil, company: nil) }

    # As a merchant leaves it before entering the company's details.
    trait :without_address do
      address { nil }
    end
  end
end
