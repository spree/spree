FactoryBot.define do
  factory :business_entity, class: Spree::BusinessEntity do
    store { Spree::Store.default || association(:store) }
    sequence(:name) { |n| "Acme Trading #{n} GmbH" }
    registration_number { 'HRB 123456' }
  end
end
