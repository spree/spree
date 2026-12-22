FactoryBot.define do
  factory :data_feed_file, class: Spree::DataFeedFile do
    association :data_feed, factory: :google_data_feed
    market { data_feed.store.default_market }
    locale { market.default_locale }

    trait :generated do
      generated_at { Time.current }
      item_count { 1 }

      after(:build) do |feed_file|
        feed_file.file.attach(io: StringIO.new('<rss version="2.0"></rss>'), filename: 'feed.xml', content_type: 'application/xml', identify: false)
      end
    end
  end
end
