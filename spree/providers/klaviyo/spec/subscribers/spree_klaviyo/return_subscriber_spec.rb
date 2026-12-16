require 'spec_helper'

RSpec.describe SpreeKlaviyo::ReturnSubscriber do
  let(:store) { @default_store }
  let(:return_record) { create(:received_return, store: store) }
  let(:event) { spree_event('return.refund_completed', { id: return_record.prefixed_id }) }

  def handle
    described_class.new.call(event)
  end

  it 'listens for the completed refund, not the refund request' do
    expect(described_class.subscription_patterns).to eq(['return.refund_completed'])
  end

  context 'with an active Klaviyo integration' do
    let!(:integration) { create(:klaviyo_integration, :active, store: store) }

    it "sends Return Refunded with the event's id and time" do
      create(:store_credit, originator: return_record, amount: 10)

      expect { handle }.to have_enqueued_job(SpreeKlaviyo::TrackEventJob).with(
        integration, return_record, 'return_refunded', event_id: event.id, published_at: event.created_at
      )
    end

    it 'sends nothing when the only refund was reversed before the subscriber ran' do
      create(:refund, :failed, originator: return_record, payment: return_record.order.payments.completed.first, amount: 10)

      expect { handle }.not_to enqueue_a_klaviyo_job
    end
  end

  it 'enqueues nothing without an active Klaviyo integration' do
    create(:klaviyo_integration, store: store, active: false)

    expect { handle }.not_to enqueue_a_klaviyo_job
  end
end
