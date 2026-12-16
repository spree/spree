require 'spec_helper'

# Stripe's documented responses, stubbed: recording needs a live account
# holding customers with saved cards.
RSpec.describe SpreeStripe::Gateway::SavedCards do
  let(:store) { @default_store }
  let(:gateway) { create(:stripe_gateway, store: store) }

  def customer_json(id, email:, default: nil)
    { id: id, object: 'customer', email: email, created: 1_700_000_000, invoice_settings: { default_payment_method: default }, default_source: nil }
  end

  def card_json(id, customer:, last4: '4242')
    {
      id: id, object: 'payment_method', type: 'card', customer: customer,
      billing_details: { name: 'Jane Doe' },
      card: { brand: 'visa', last4: last4, exp_month: 12, exp_year: 2030, fingerprint: "fp_#{id}" }
    }
  end

  def list_json(data, has_more: false)
    { object: 'list', data: data, has_more: has_more, url: '/v1/test' }.to_json
  end

  def stub_stripe(path, query: {}, status: 200, body: nil)
    stub_request(:get, "https://api.stripe.com/v1/#{path}").
      with(query: hash_including(query)).
      to_return(status: status, body: body, headers: { 'Content-Type' => 'application/json' })
  end

  it 'links saved cards and verifies them' do
    expect(gateway.supports_saved_card_linking?).to be(true)
    expect(gateway.supports_saved_card_verification?).to be(true)
  end

  describe '#link_saved_cards' do
    it 'walks customers and their cards page by page' do
      stub_stripe('customers', query: { 'limit' => '100' },
                               body: list_json([customer_json('cus_1', email: 'jane@example.com', default: 'pm_2')], has_more: true))
      stub_stripe('customers', query: { 'starting_after' => 'cus_1' },
                               body: list_json([customer_json('cus_2', email: nil)]))
      stub_stripe('payment_methods', query: { 'customer' => 'cus_1', 'type' => 'card' },
                                     body: list_json([card_json('pm_1', customer: 'cus_1')], has_more: true))
      stub_stripe('payment_methods', query: { 'customer' => 'cus_1', 'starting_after' => 'pm_1' },
                                     body: list_json([card_json('pm_2', customer: 'cus_1', last4: '0005')]))
      stub_stripe('payment_methods', query: { 'customer' => 'cus_2' }, body: list_json([]))

      customers = []
      gateway.link_saved_cards(store: store) { |customer| customers << customer }

      expect(customers.map(&:profile_id)).to eq(%w[cus_1 cus_2])
      jane = customers.first
      expect(jane).to have_attributes(email: 'jane@example.com', default_payment_profile_id: 'pm_2',
                                      created_at: Time.zone.at(1_700_000_000))
      expect(jane.cards.map(&:payment_profile_id)).to eq(%w[pm_1 pm_2])
      expect(jane.cards.last).to have_attributes(
        customer_profile_id: 'cus_1', brand: 'visa', last_digits: '0005', month: 12, year: 2030,
        name: 'Jane Doe', fingerprint: 'fp_pm_2'
      )
      expect(customers.last.cards).to be_empty
    end

    it 'resumes after a customer and lists only those created since a time' do
      since = Time.zone.parse('2026-01-01')
      request = stub_stripe('customers', query: { 'starting_after' => 'cus_9', 'created' => { 'gte' => since.to_i.to_s } },
                                         body: list_json([]))

      gateway.link_saved_cards(store: store, since: since, after: 'cus_9') { |_customer| nil }

      expect(request).to have_been_requested
    end

    it 'waits and retries when Stripe rate-limits the account' do
      allow(gateway).to receive(:wait_for_rate_limit)
      stub_request(:get, %r{/v1/customers}).
        to_return({ status: 429, body: { error: { type: 'invalid_request_error', code: 'rate_limit', message: 'Too many requests' } }.to_json },
                  { status: 200, body: list_json([]) })

      expect { gateway.link_saved_cards(store: store) { |_customer| nil } }.not_to raise_error
      expect(gateway).to have_received(:wait_for_rate_limit).with(1)
    end

    it "raises Stripe's own words for any other error" do
      stub_stripe('customers', status: 401,
                               body: { error: { type: 'invalid_request_error', message: 'Invalid API Key provided' } }.to_json)

      expect { gateway.link_saved_cards(store: store) { |_customer| nil } }.
        to raise_error(Spree::Core::GatewayError, 'Invalid API Key provided')
    end
  end

  describe '#verify_saved_card' do
    it "confirms a card of that customer, with the provider's details" do
      stub_stripe('payment_methods/pm_1', body: card_json('pm_1', customer: 'cus_1').to_json)
      stub_stripe('customers/cus_1', body: customer_json('cus_1', email: 'jane@example.com').to_json)

      card = gateway.verify_saved_card(customer_profile_id: 'cus_1', payment_profile_id: 'pm_1')

      expect(card).to have_attributes(payment_profile_id: 'pm_1', customer_profile_id: 'cus_1',
                                      customer_email: 'jane@example.com', last_digits: '4242',
                                      customer_created_at: Time.zone.at(1_700_000_000))
    end

    it "refuses another customer's card" do
      stub_stripe('payment_methods/pm_1', body: card_json('pm_1', customer: 'cus_other').to_json)

      expect(gateway.verify_saved_card(customer_profile_id: 'cus_1', payment_profile_id: 'pm_1')).to be_nil
    end

    it 'refuses a card from another Stripe account, which this one cannot find' do
      stub_stripe('payment_methods/pm_elsewhere', status: 404,
                                                  body: { error: { type: 'invalid_request_error', code: 'resource_missing',
                                                                   message: 'No such PaymentMethod' } }.to_json)

      expect(gateway.verify_saved_card(customer_profile_id: 'cus_1', payment_profile_id: 'pm_elsewhere')).to be_nil
    end

    it 'refuses a deleted customer' do
      stub_stripe('payment_methods/pm_1', body: card_json('pm_1', customer: 'cus_1').to_json)
      stub_stripe('customers/cus_1', body: { id: 'cus_1', object: 'customer', deleted: true }.to_json)

      expect(gateway.verify_saved_card(customer_profile_id: 'cus_1', payment_profile_id: 'pm_1')).to be_nil
    end

    it 'never sends an id that is not shaped like a Stripe id' do
      expect(gateway.verify_saved_card(customer_profile_id: 'cus_1', payment_profile_id: '../customers/cus_2')).to be_nil
      expect(WebMock).not_to have_requested(:get, /api.stripe.com/)
    end
  end
end
