require 'spec_helper'

RSpec.describe SpreeStripeTax::Integration do
  it 'shows the Stripe logo on the integration tile' do
    expect(described_class.logo_url).to eq('https://spreecommerce.org/docs/images/integrations/logos/stripe.png')
  end

  it 'uses the same wire name as the tax lines' do
    expect(described_class.api_type).to eq('stripe_tax')
    expect(SpreeStripeTax::TaxProvider.api_type).to eq('stripe_tax')
  end

  it 'checks registrations and does not create a calculation' do
    integration = build(:stripe_tax_integration)
    integration.connection_error_message = 'stale'
    client = instance_double(SpreeStripeTax::Client)
    allow(integration).to receive(:client).and_return(client)
    allow(client).to receive(:ping).and_return(true)
    expect(client).not_to receive(:create_calculation)

    expect(integration.can_connect?).to be(true)
    expect(integration.connection_error_message).to be_nil
  end

  it 'reports a bad key or a missing permission without the Stripe message' do
    integration = build(:stripe_tax_integration)
    client = instance_double(SpreeStripeTax::Client)
    allow(integration).to receive(:client).and_return(client)
    allow(client).to receive(:ping).and_raise(
      SpreeStripeTax::RequestError.new('Invalid Stripe API key or insufficient permissions.', status: 403,
                                       details: { 'type' => 'Stripe::PermissionError' })
    )

    expect(integration.can_connect?).to be(false)
    expect(integration.connection_error_message).to eq('Invalid Stripe API key or insufficient permissions.')
  end

  it 'keeps the message when Stripe refuses for another reason' do
    integration = build(:stripe_tax_integration)
    client = instance_double(SpreeStripeTax::Client)
    allow(integration).to receive(:client).and_return(client)
    allow(client).to receive(:ping).and_raise(
      SpreeStripeTax::RequestError.new('Timed out', status: nil, details: { 'type' => 'Stripe::APIConnectionError' })
    )

    expect(integration.can_connect?).to be(false)
    expect(integration.connection_error_message).to eq('Timed out')
  end

  it 'passes the call log through only while logging is on' do
    integration = build(:stripe_tax_integration)
    allow(SpreeStripeTax::Client).to receive(:new)

    expect(described_class.call_log?).to be(true)
    integration.client
    expect(SpreeStripeTax::Client).to have_received(:new).with(api_key: 'rk_test_stripe_tax', log: nil)

    integration.preferred_logging_enabled = true
    integration.client
    expect(SpreeStripeTax::Client).to have_received(:new).with(api_key: 'rk_test_stripe_tax', log: integration.method(:log_call))
  end
end
