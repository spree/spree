require 'spec_helper'

# A password reset token sets a new password for whoever holds it, so no job
# carrying it may leave it readable in the queue.
RSpec.describe 'Store password reset tokens in queued jobs', type: :request, events: true do
  include_context 'API v3 Store'

  let!(:customer) { create(:user, email: 'customer@example.com') }
  let(:reset_token) { 'live-reset-token-value' }

  before do
    allow(Spree::Api::Config).to receive(:webhooks_enabled).and_return(true)
    create(:webhook_endpoint, store: store, subscriptions: ['customer.password_reset_requested'])
    allow_any_instance_of(Spree.customer_class).to receive(:generate_token_for).and_call_original
    allow_any_instance_of(Spree.customer_class).to receive(:generate_token_for).with(:password_reset).and_return(reset_token)
  end

  it 'holds no readable reset token in any job it queues' do
    perform_enqueued_jobs(only: Spree::Events::SubscriberJob) do
      post '/api/v3/store/password_resets', params: { email: customer.email }, headers: api_key_headers, as: :json
    end
    expect(response).to have_http_status(:accepted)

    jobs = enqueued_jobs + performed_jobs
    expect(jobs.pluck('job_class')).to include('Spree::Events::SubscriberJob', 'Spree::WebhookDeliveryJob')
    expect(jobs.to_json).not_to include(reset_token)
  end

  it 'still sends the live token to the webhook endpoint' do
    stub_request(:post, Spree::WebhookEndpoint.last.url).to_return(status: 200, body: '{}')

    perform_enqueued_jobs do
      post '/api/v3/store/password_resets', params: { email: customer.email }, headers: api_key_headers, as: :json
    end

    expect(WebMock).to(have_requested(:post, Spree::WebhookEndpoint.last.url).
      with { |request| JSON.parse(request.body)['data']['reset_token'] == reset_token })
  end
end
