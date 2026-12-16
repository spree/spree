FactoryBot.define do
  factory :saved_card_sync, class: 'Spree::SavedCardSync' do
    store { Spree::Store.default || create(:store) }
    payment_method { create(:credit_card_payment_method, store: store) }
  end
end
