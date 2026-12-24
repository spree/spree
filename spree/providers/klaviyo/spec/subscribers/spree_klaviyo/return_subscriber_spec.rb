require 'spec_helper'

RSpec.describe SpreeKlaviyo::ReturnSubscriber do
  use_record_fixtures

  let(:store) { @default_store }
  let(:return_record) do
    Spree::Return.create!(
      order: spree_orders(:shipped),
      store: store,
      stock_location: spree_stock_locations(:warehouse),
      status: 'received',
      approved_at: 1.day.ago,
      received_at: Time.current,
      return_line_items: [Spree::ReturnLineItem.new(
        fulfillment_item: spree_fulfillment_items(:shipped),
        line_item: spree_line_items(:shipped),
        variant: spree_line_items(:shipped).variant,
        quantity: 1,
        received_quantity: 1
      )]
    )
  end
  let(:event) { spree_event('return.refund_completed', { id: return_record.prefixed_id }) }

  def handle
    described_class.new.call(event)
  end

  it 'listens for the completed refund, not the refund request' do
    expect(described_class.subscription_patterns).to eq(['return.refund_completed'])
  end

  context 'with an active Klaviyo integration' do
    # Activation calls Klaviyo, so an active integration is saved as inactive
    # and switched on without the connection check.
    let!(:integration) do
      Spree::Integrations::Klaviyo.create!(
        preferred_klaviyo_private_api_key: 'pk_test_key',
        preferred_default_newsletter_list_id: 'LIST01',
        store: store
      ).tap { |record| record.update_column(:active, true) }
    end

    it "sends Return Refunded with the event's id and time" do
      Spree::StoreCredit.create!(
        customer: spree_customers(:jane),
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        originator: return_record,
        amount: 10
      )

      expect { handle }.to have_enqueued_job(SpreeKlaviyo::TrackEventJob).with(
        integration, return_record, 'return_refunded', event_id: event.id, published_at: event.created_at
      )
    end

    it 'sends nothing when the only refund was reversed before the subscriber ran' do
      Spree::Refund.create!(
        transaction_id: 'refund-1',
        reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
        status: 'failed',
        failure_reason: 'Refused by the provider',
        originator: return_record,
        payment: return_record.order.payments.completed.first,
        amount: 10
      )

      expect { handle }.not_to enqueue_a_klaviyo_job
    end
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
