FactoryBot.define do
  factory :integration_log, class: Spree::IntegrationLog do
    integration
    operation { 'create_transaction' }
    status { 200 }
    duration_ms { 120 }
    request { { 'code' => 'R123456789' } }
    response { { 'totalTax' => 8.88 } }
  end
end
