require 'spec_helper'

RSpec.describe Spree::Api::V3::Webhooks::PaymentsController, type: :controller do
  use_record_fixtures

  render_views

  let(:store) { @default_store }
  let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1') }

  describe 'POST #create' do
    context 'when webhook event is unsupported' do
      before do
        allow_any_instance_of(Spree::PaymentMethod).to receive(:parse_webhook_event).and_return(nil)
      end

      it 'returns ok without processing' do
        post :create, params: { payment_method_id: payment_method.prefixed_id }

        expect(response).to have_http_status(:ok)
      end
    end

    it 'asks for the event again while the payment session is not saved yet' do
      allow_any_instance_of(Spree::PaymentMethod).to receive(:parse_webhook_event).
        and_raise(Spree::PaymentMethod::WebhookSessionPendingError)

      post :create, params: { payment_method_id: payment_method.prefixed_id }

      expect(response).to have_http_status(:service_unavailable)
    end

    context 'when signature verification fails' do
      before do
        allow_any_instance_of(Spree::PaymentMethod).to receive(:parse_webhook_event)
          .and_raise(Spree::PaymentMethod::WebhookSignatureError)
      end

      it 'returns unauthorized' do
        post :create, params: { payment_method_id: payment_method.prefixed_id }

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when payment method is not found' do
      it 'returns not found' do
        post :create, params: { payment_method_id: 'pm_nonexistent' }

        expect(response).to have_http_status(:not_found)
      end
    end

    # Providers call back without an API key or store header, so the request
    # host names the default store — the payment method decides the store.
    context 'when the payment method belongs to another store' do
      let(:other_store) { spree_stores(:other) }
      let(:other_payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 2', store: other_store) }
      let(:order) { spree_orders(:draft).tap { |order| order.update_columns(store_id: other_store.id) } }
      let(:payment_session) do
        Spree::PaymentSessions::Bogus.create!(
          order: order, payment_method: other_payment_method, external_id: 'bogus_1', status: 'pending', currency: 'USD', amount: order.total
        )
      end
      let(:handled_in) { [] }

      before do
        request.host = store.url
        allow_any_instance_of(Spree::PaymentMethod).to receive(:parse_webhook_event) do
          handled_in << Spree::Current.store
          { action: :captured, payment_session: payment_session, metadata: {} }
        end
      end

      it 'processes the webhook in that store' do
        expect {
          post :create, params: { payment_method_id: other_payment_method.prefixed_id }
        }.to have_enqueued_job(Spree::Payments::HandleWebhookJob).with(
          payment_method_id: other_payment_method.id,
          action: 'captured',
          payment_session_id: payment_session.id,
          metadata: {}
        )

        expect(response).to have_http_status(:ok)
        expect(handled_in).to eq([other_store])
      end

      it 'returns unauthorized when the signature does not verify' do
        allow_any_instance_of(Spree::PaymentMethod).to receive(:parse_webhook_event)
          .and_raise(Spree::PaymentMethod::WebhookSignatureError)

        expect {
          post :create, params: { payment_method_id: other_payment_method.prefixed_id }
        }.not_to have_enqueued_job(Spree::Payments::HandleWebhookJob)

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when an unexpected error occurs' do
      before do
        allow_any_instance_of(Spree::PaymentMethod).to receive(:parse_webhook_event)
          .and_raise(StandardError, 'unexpected')
      end

      it 'returns ok to prevent gateway retries' do
        expect(Rails.error).to receive(:report).with(kind_of(StandardError), hash_including(source: 'spree.webhooks.payments'))

        post :create, params: { payment_method_id: payment_method.prefixed_id }

        expect(response).to have_http_status(:ok)
      end
    end

    context 'when webhook is processed successfully' do
      let(:order) { spree_orders(:draft) }
      let(:payment_session) do
        Spree::PaymentSessions::Bogus.create!(
          order: order, payment_method: payment_method, external_id: 'bogus_1', status: 'pending', currency: 'USD', amount: order.total
        )
      end

      before do
        allow_any_instance_of(Spree::PaymentMethod).to receive(:parse_webhook_event).and_return(
          { action: :captured, payment_session: payment_session, metadata: {} }
        )
      end

      it 'returns ok' do
        post :create, params: { payment_method_id: payment_method.prefixed_id }

        expect(response).to have_http_status(:ok)
      end

      it 'refuses the delivery when the job could not be queued, so the provider sends it again' do
        allow(Spree::Payments::HandleWebhookJob).to receive(:set).and_raise(ActiveJob::EnqueueError, 'queue down')

        post :create, params: { payment_method_id: payment_method.prefixed_id }

        expect(response).to have_http_status(:service_unavailable)
      end

      it 'refuses an outcome the queue did not accept' do
        allow_any_instance_of(Spree::PaymentMethod).to receive(:parse_webhook_event).and_return(
          { action: :refund_failed, reference: 'PSP-REFUND-1', metadata: {} }
        )
        # What Active Job's perform_later answers when the adapter did not take the job.
        allow(Spree::Payments::HandleModificationWebhookJob).to receive(:perform_later).and_return(false)

        post :create, params: { payment_method_id: payment_method.prefixed_id }

        expect(response).to have_http_status(:service_unavailable)
      end

      it 'refuses the delivery when the queue backend raises an error of its own' do
        allow(Spree::Payments::HandleWebhookJob).to receive(:set).and_raise(IOError, 'connection refused')

        post :create, params: { payment_method_id: payment_method.prefixed_id }

        expect(response).to have_http_status(:service_unavailable)
      end

      it 'enqueues HandleWebhookJob with a delay' do
        freeze_time do
          expect {
            post :create, params: { payment_method_id: payment_method.prefixed_id }
          }.to have_enqueued_job(Spree::Payments::HandleWebhookJob)
            .at(30.seconds.from_now)
            .with(
              payment_method_id: payment_method.id,
              action: 'captured',
              payment_session_id: payment_session.id,
              metadata: {}
            )
        end
      end

      context 'when the session failed' do
        before do
          allow_any_instance_of(Spree::PaymentMethod).to receive(:parse_webhook_event).and_return(
            { action: :failed, payment_session: payment_session, metadata: {} }
          )
        end

        it 'waits for the checkout request it may race, by default' do
          freeze_time do
            expect {
              post :create, params: { payment_method_id: payment_method.prefixed_id }
            }.to have_enqueued_job(Spree::Payments::HandleWebhookJob).at(30.seconds.from_now)
          end
        end

        it 'records the decline at once for a gateway whose failed sessions can still be paid' do
          allow_any_instance_of(Spree::PaymentMethod).to receive(:delay_session_failure_webhooks?).and_return(false)

          freeze_time do
            expect {
              post :create, params: { payment_method_id: payment_method.prefixed_id }
            }.to have_enqueued_job(Spree::Payments::HandleWebhookJob).at(Time.current)
          end
        end
      end

      it 'still delays a settled session for a gateway that records declines at once' do
        allow_any_instance_of(Spree::PaymentMethod).to receive(:delay_session_failure_webhooks?).and_return(false)

        freeze_time do
          expect {
            post :create, params: { payment_method_id: payment_method.prefixed_id }
          }.to have_enqueued_job(Spree::Payments::HandleWebhookJob).at(30.seconds.from_now)
        end
      end

      it "enqueues the parser's metadata" do
        allow_any_instance_of(Spree::PaymentMethod).to receive(:parse_webhook_event).and_return(
          { action: :captured, payment_session: payment_session, metadata: { 'psp_reference' => 'PSP123' } }
        )

        expect {
          post :create, params: { payment_method_id: payment_method.prefixed_id }
        }.to have_enqueued_job(Spree::Payments::HandleWebhookJob).with(
          hash_including(metadata: { 'psp_reference' => 'PSP123' })
        )
      end

      it 'routes the outcome of a capture, void or refund to the modification job, by reference' do
        allow_any_instance_of(Spree::PaymentMethod).to receive(:parse_webhook_event).and_return(
          { action: :refund_failed, reference: 'PSP-REFUND-1', metadata: { 'reason' => 'Refused' } }
        )

        freeze_time do
          expect {
            post :create, params: { payment_method_id: payment_method.prefixed_id }
          }.to have_enqueued_job(Spree::Payments::HandleModificationWebhookJob).with(
            payment_method_id: payment_method.id, action: 'refund_failed', reference: 'PSP-REFUND-1', payment_id: nil,
            metadata: { 'reason' => 'Refused' }, received_at: Time.current.iso8601
          )
        end
        expect(response).to have_http_status(:ok)
      end

      it 'passes the payment a capture outcome names' do
        payment = create_payment(
          order: spree_orders(:placed),
          response_code: 'BGS-1',
          payment_method: payment_method,
          status: 'processing'
        )
        allow_any_instance_of(Spree::PaymentMethod).to receive(:parse_webhook_event).and_return(
          { action: :capture_succeeded, reference: 'PSP-CAPTURE-1', payment: payment, metadata: { 'amount' => '10.0' } }
        )

        expect {
          post :create, params: { payment_method_id: payment_method.prefixed_id }
        }.to have_enqueued_job(Spree::Payments::HandleModificationWebhookJob).with(
          hash_including(reference: 'PSP-CAPTURE-1', payment_id: payment.id, metadata: { 'amount' => '10.0' })
        )
      end

      it 'enqueues empty metadata when the parser returns none' do
        allow_any_instance_of(Spree::PaymentMethod).to receive(:parse_webhook_event).and_return(
          { action: :captured, payment_session: payment_session }
        )

        expect {
          post :create, params: { payment_method_id: payment_method.prefixed_id }
        }.to have_enqueued_job(Spree::Payments::HandleWebhookJob).with(hash_including(metadata: {}))
      end
    end
  end
end
