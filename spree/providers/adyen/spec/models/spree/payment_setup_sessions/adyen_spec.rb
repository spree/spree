require 'spec_helper'

RSpec.describe Spree::PaymentSetupSessions::Adyen do
  use_record_fixtures

  it 'loads under its stored name' do
    setup_session = described_class.create!(
      customer: spree_customers(:jane),
      payment_method: SpreeAdyen::Gateway.create!(
        name: 'Adyen 1',
        preferences: { api_key: 'adyen_api_key_test', merchant_account: 'SpreeTestECOM', test_mode: true }
      ),
      external_id: 'CSSETUP000000001',
      external_data: { 'session_data' => 'Ab02b4c0!SESSIONDATA' }
    )

    expect(Spree::PaymentSetupSession.find(setup_session.id)).to be_a(described_class)
  end
end
