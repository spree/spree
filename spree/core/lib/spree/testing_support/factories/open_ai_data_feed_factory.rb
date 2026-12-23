FactoryBot.define do
  factory :open_ai_data_feed, class: Spree::DataFeed::OpenAi do
    active         { true }
    association :store, factory: :store
    name           { 'ChatGPT' }
  end
end
