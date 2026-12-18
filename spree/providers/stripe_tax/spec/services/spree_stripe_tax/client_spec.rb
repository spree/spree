require 'spec_helper'

RSpec.describe SpreeStripeTax::Client do
  subject(:client) { described_class.allocate }

  let(:calculations) { instance_double(Stripe::Tax::CalculationService) }
  let(:tax_codes) { instance_double(Stripe::TaxCodeService) }

  before do
    client.instance_variable_set(:@calculations, calculations)
    client.instance_variable_set(:@tax_codes, tax_codes)
  end

  it 'expands the line items and their breakdowns' do
    allow(calculations).to receive(:create).and_return('id' => 'taxcalc_1', 'line_items' => { 'data' => [] })

    client.create_calculation(currency: 'usd')

    expect(calculations).to have_received(:create).with(hash_including(expand: described_class::EXPAND, currency: 'usd'))
  end

  it 'pages the tax codes' do
    allow(tax_codes).to receive(:list).and_return(
      { 'data' => [{ 'id' => 'txcd_1' }], 'has_more' => true },
      { 'data' => [{ 'id' => 'txcd_2' }], 'has_more' => false }
    )

    expect(client.list_tax_codes.map { |code| code['id'] }).to eq(%w[txcd_1 txcd_2])
    expect(tax_codes).to have_received(:list).with({ limit: 100, starting_after: 'txcd_1' })
  end

  it 'does not retry a call' do
    allow(Stripe::StripeConfiguration).to receive(:client_init).and_call_original

    described_class.new(api_key: 'rk_test_stripe_tax').send(:requestor)

    expect(Stripe::StripeConfiguration).to have_received(:client_init).with(hash_including(max_network_retries: 0))
  end

  it 'logs the operation, status, duration and both bodies' do
    entries = []
    client.instance_variable_set(:@log, ->(**entry) { entries << entry })
    calculation = {
      'id' => 'taxcalc_1',
      'line_items' => { 'data' => [], 'has_more' => false },
      'customer_details' => {
        'address' => { 'line1' => '500 Pine St' },
        'tax_ids' => [{ 'type' => 'us_ein', 'value' => '12-3456789' }]
      }
    }
    calculation.define_singleton_method(:last_response) { Struct.new(:http_status).new(200) }
    allow(calculations).to receive(:create).and_return(calculation)

    client.create_calculation(
      currency: 'usd',
      customer_details: {
        address: { line1: '500 Pine St' },
        tax_ids: [{ type: 'us_ein', value: '12-3456789' }]
      }
    )

    entry = entries.sole
    expect(entry).to include(
      operation: 'create_calculation', status: 200, error: nil,
      request: hash_including('currency' => 'usd', 'expand' => described_class::EXPAND)
    )
    expect(entry[:duration_ms]).to be_a(Integer)
    expect(entry.to_json).not_to include('500 Pine St')
    expect(entry.to_json).not_to include('12-3456789')
  end

  it 'logs a Stripe error and raises a request error' do
    entries = []
    client.instance_variable_set(:@log, ->(**entry) { entries << entry })
    allow(calculations).to receive(:create).and_raise(Stripe::APIConnectionError.new('Timed out'))

    expect { client.create_calculation(currency: 'usd') }.to raise_error(SpreeStripeTax::RequestError, 'Timed out') { |error|
      expect(error.status).to be_nil
      expect(error.details).to eq('code' => nil, 'param' => nil, 'type' => 'Stripe::APIConnectionError')
    }
    expect(entries.sole).to include(operation: 'create_calculation', status: nil, error: 'Stripe::APIConnectionError')
  end

  it 'does not log an authentication message' do
    entries = []
    client.instance_variable_set(:@log, ->(**entry) { entries << entry })
    allow(calculations).to receive(:create).and_raise(
      Stripe::AuthenticationError.new('Invalid API Key provided: rk_test_secret', http_status: 401)
    )

    expect { client.create_calculation(currency: 'usd') }.to raise_error(
      SpreeStripeTax::RequestError, 'Invalid Stripe API key or insufficient permissions.'
    )
    expect(entries.sole).to include(operation: 'create_calculation', status: 401, error: 'Stripe::AuthenticationError')
    expect(entries.sole[:error]).not_to include('rk_test_secret')
  end

  it 'raises when a later page is empty' do
    allow(tax_codes).to receive(:list).and_return(
      { 'data' => [{ 'id' => 'txcd_1' }], 'has_more' => true },
      { 'data' => [], 'has_more' => true }
    )

    expect { client.list_tax_codes }.to raise_error(SpreeStripeTax::RequestError, 'Stripe Tax returned another page with no records.') { |error|
      expect(error.status).to be_nil
      expect(error.details).to be_nil
    }
  end

  it 'stops when the next page repeats the cursor' do
    allow(tax_codes).to receive(:list).and_return(
      { 'data' => [{ 'id' => 'txcd_1' }], 'has_more' => true },
      { 'data' => [{ 'id' => 'txcd_1' }], 'has_more' => true }
    )

    expect { client.list_tax_codes }.to raise_error(SpreeStripeTax::RequestError, 'Stripe Tax repeated a pagination cursor.')
  end

  it 'returns a ping as a hash' do
    registrations = instance_double(Stripe::Tax::RegistrationService)
    client.instance_variable_set(:@registrations, registrations)
    allow(registrations).to receive(:list).and_return('data' => [{ 'id' => 'taxreg_1' }], 'has_more' => false)

    expect(client.ping).to eq('data' => [{ 'id' => 'taxreg_1' }], 'has_more' => false)
  end
end
