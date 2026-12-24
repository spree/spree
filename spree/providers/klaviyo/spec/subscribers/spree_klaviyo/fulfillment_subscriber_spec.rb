require 'spec_helper'

RSpec.describe SpreeKlaviyo::FulfillmentSubscriber do
  use_record_fixtures

  let(:store) { @default_store }
  let(:fulfillment) { spree_orders(:placed).fulfillments.first }

  def handle(metadata: {})
    described_class.new.call(spree_event('fulfillment.fulfilled', { id: fulfillment.prefixed_id }, metadata: metadata))
  end

  it 'sends Fulfilled Order with the notify choice' do
    integration = Spree::Integrations::Klaviyo.create!(
      preferred_klaviyo_private_api_key: 'pk_test_key',
      preferred_default_newsletter_list_id: 'LIST01',
      store: store
    ).tap { |record| record.update_column(:active, true) }

    expect { handle(metadata: { notify_customer: false }) }.
      to have_enqueued_job(SpreeKlaviyo::TrackEventJob).with(integration, fulfillment, 'fulfilled_order', notify_customer: false)
  end

  it 'enqueues nothing without an active Klaviyo integration' do
    Spree::Integrations::Klaviyo.create!(
      preferred_klaviyo_private_api_key: 'pk_test_key',
      preferred_default_newsletter_list_id: 'LIST01',
      store: store,
      active: false
    )

    expect { handle }.not_to enqueue_a_klaviyo_job
  end
end
