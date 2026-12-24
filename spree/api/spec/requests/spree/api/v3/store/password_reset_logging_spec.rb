require 'spec_helper'

# A password reset token sets a new password for whoever holds it. It has to
# reach every event subscriber, but must never be printed in the log, where
# anyone with access to the log pipeline could read it.
RSpec.describe 'Store password reset token in the log', type: :request, events: true do
  include_context 'API v3 Store'

  let!(:customer) do
    Spree.customer_class.create!(
      password: 'secret123',
      first_name: 'Jane',
      last_name: 'Doe',
      email: 'customer@example.com'
    )
  end
  let(:reset_token) { 'live-reset-token-value' }
  let(:log) { StringIO.new }
  let(:logger) { ActiveSupport::Logger.new(log).tap { |l| l.level = :debug } }

  before do
    allow(Spree::Api::Config).to receive(:webhooks_enabled).and_return(true)
    Spree::WebhookEndpoint.create!(
      name: 'Endpoint 1',
      url: 'https://example.com/webhooks/1',
      store: store,
      subscriptions: ['customer.password_reset_requested']
    )
    stub_request(:post, Spree::WebhookEndpoint.last.url).to_return(status: 200, body: '{}')
    allow_any_instance_of(Spree.customer_class).to receive(:generate_token_for).and_call_original
    allow_any_instance_of(Spree.customer_class).to receive(:generate_token_for).with(:password_reset).and_return(reset_token)

    allow(Rails).to receive(:logger).and_return(logger)
    allow(ActiveJob::Base).to receive(:logger).and_return(logger)
    Spree::EventLogSubscriber.attach_to_notifications
  end

  after { Spree::EventLogSubscriber.detach_from_notifications }

  def request_reset
    perform_enqueued_jobs do
      post '/api/v3/store/password_resets', params: { email: customer.email }, headers: api_key_headers, as: :json
    end
    expect(response).to have_http_status(:accepted)
  end

  it 'never prints the token while the event and its webhook are processed' do
    request_reset

    expect(log.string).to include('customer.password_reset_requested', 'Spree::Events::SubscriberJob', 'Spree::WebhookDeliveryJob')
    expect(log.string).not_to include(reset_token)
  end

  it 'still sends the live token to the webhook endpoint' do
    request_reset

    expect(WebMock).to(have_requested(:post, Spree::WebhookEndpoint.last.url).
      with { |request| JSON.parse(request.body)['data']['reset_token'] == reset_token })
  end
end
