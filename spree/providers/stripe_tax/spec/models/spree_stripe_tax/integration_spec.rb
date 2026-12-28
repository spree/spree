require 'spec_helper'

RSpec.describe SpreeStripeTax::Integration do
  def integration(**attributes)
    described_class.new({ store: @default_store, preferred_restricted_key: 'rk_test_stripe_tax' }.merge(attributes))
  end

  it 'shows the Stripe logo on the integration tile' do
    expect(described_class.logo_url).to eq('https://spreecommerce.org/docs/images/integrations/logos/stripe.png')
  end

  it 'uses the same wire name as the tax lines' do
    expect(described_class.api_type).to eq('stripe_tax')
    expect(SpreeStripeTax::TaxProvider.api_type).to eq('stripe_tax')
  end

  it 'checks registrations and does not create a calculation' do
    record = integration
    record.connection_error_message = 'stale'
    client = instance_double(SpreeStripeTax::Client)
    allow(record).to receive(:client).and_return(client)
    allow(client).to receive(:ping).and_return(true)
    expect(client).not_to receive(:create_calculation)

    expect(record.can_connect?).to be(true)
    expect(record.connection_error_message).to be_nil
  end

  it 'reports a bad key or a missing permission without the Stripe message' do
    record = integration
    client = instance_double(SpreeStripeTax::Client)
    allow(record).to receive(:client).and_return(client)
    allow(client).to receive(:ping).and_raise(
      SpreeStripeTax::RequestError.new('Invalid Stripe API key or insufficient permissions.', status: 403,
                                       details: { 'type' => 'Stripe::PermissionError' })
    )

    expect(record.can_connect?).to be(false)
    expect(record.connection_error_message).to eq('Invalid Stripe API key or insufficient permissions.')
  end

  it 'keeps the message when Stripe refuses for another reason' do
    record = integration
    client = instance_double(SpreeStripeTax::Client)
    allow(record).to receive(:client).and_return(client)
    allow(client).to receive(:ping).and_raise(
      SpreeStripeTax::RequestError.new('Timed out', status: nil, details: { 'type' => 'Stripe::APIConnectionError' })
    )

    expect(record.can_connect?).to be(false)
    expect(record.connection_error_message).to eq('Timed out')
  end

  it 'passes the call log through only while logging is on' do
    record = integration
    allow(SpreeStripeTax::Client).to receive(:new)

    expect(described_class.call_log?).to be(true)
    record.client
    expect(SpreeStripeTax::Client).to have_received(:new).with(api_key: 'rk_test_stripe_tax', log: nil)

    record.preferred_logging_enabled = true
    record.client
    expect(SpreeStripeTax::Client).to have_received(:new).with(api_key: 'rk_test_stripe_tax', log: record.method(:log_call))
  end
end
