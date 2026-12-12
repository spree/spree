require 'spec_helper'

RSpec.describe SpreeKlaviyo::ReturnSubscriber do
  let(:store) { @default_store }
  let(:return_record) { create(:received_return, store: store) }
  let(:event) { spree_event('return.refunded', { id: return_record.prefixed_id }) }

  def handle
    described_class.new.call(event)
  end

  context 'with an active Klaviyo integration' do
    let!(:integration) { create(:klaviyo_integration, :active, store: store) }

    it "sends Return Refunded with the event's id and time" do
      create(:store_credit, originator: return_record, amount: 10)

      expect { handle }.to have_enqueued_job(SpreeKlaviyo::TrackEventJob).with(
        integration, return_record, 'return_refunded', event_id: event.id, published_at: event.created_at
      )
    end

    it 'sends nothing when nothing was refunded' do
      expect { handle }.not_to enqueue_a_klaviyo_job
    end

    context 'when the provider has yet to confirm the refund' do
      let(:refund) { create(:refund, :requested, originator: return_record, payment: return_record.order.payments.completed.first, amount: 10) }

      def confirm(metadata = { confirmed_by_provider: true })
        refund.update!(status: 'completed')
        confirmation = spree_event('payment.refunded', { id: refund.payment.prefixed_id },
                                   metadata: { refund_id: refund.prefixed_id }.merge(metadata).stringify_keys)
        described_class.new.call(confirmation)
      end

      it 'sends nothing while the refund is requested' do
        refund

        expect { handle }.not_to enqueue_a_klaviyo_job
      end

      it 'sends Return Refunded once the provider confirms it' do
        expect { confirm }.to have_enqueued_job(SpreeKlaviyo::TrackEventJob).with(
          integration, return_record, 'return_refunded', event_id: anything, published_at: anything
        )
      end

      it 'tracks what did go back once the provider fails the last refund' do
        create(:refund, originator: return_record, payment: refund.payment, amount: 1)
        refund.update!(status: 'failed')
        failure = spree_event('refund.failed', { id: refund.prefixed_id }, metadata: { 'confirmed_by_provider' => true })

        expect { described_class.new.call(failure) }.to have_enqueued_job(SpreeKlaviyo::TrackEventJob).with(
          integration, return_record, 'return_refunded', event_id: failure.id, published_at: failure.created_at
        )
      end

      # A refund the gateway completed at once is announced by return.refunded.
      it 'ignores a refund the gateway completed at once' do
        expect { confirm({}) }.not_to enqueue_a_klaviyo_job
      end
    end
  end

  it 'enqueues nothing without an active Klaviyo integration' do
    create(:store_credit, originator: return_record, amount: 10)
    create(:klaviyo_integration, store: store, active: false)

    expect { handle }.not_to enqueue_a_klaviyo_job
  end
end
