FactoryBot.define do
  factory :api_key, class: Spree::ApiKey do
    sequence(:name) { |n| "API key #{n}" }
    key_type { 'publishable' }
    # The column defaults to true; specs opt in with the :server_side trait so
    # a plain key behaves like one shipped to a browser.
    server_side { false }
    store

    trait :publishable do
      key_type { 'publishable' }
    end

    trait :server_side do
      key_type { 'publishable' }
      server_side { true }
    end

    trait :secret do
      key_type { 'secret' }
      scopes { ['write_all'] }
    end

    trait :revoked do
      revoked_at { Time.current }
    end
  end
end
