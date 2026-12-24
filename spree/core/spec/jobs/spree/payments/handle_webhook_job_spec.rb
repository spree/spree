require 'spec_helper'

RSpec.describe Spree::Payments::HandleWebhookJob, type: :job do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:draft) }
  let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1') }
  let(:payment_session) do
    Spree::PaymentSessions::Bogus.create!(
      external_id: 'bogus_1',
      external_data: { 'client_secret' => 'bogus_secret_1' },
      status: 'pending',
      currency: 'USD',
      order: order,
      payment_method: payment_method,
      amount: order.total
    )
  end

  before do
    order.shipments.each { |s| s.update_column(:state, 'ready') }
  end

  describe '#perform' do
    it 'calls the HandleWebhook service with correct arguments' do
      handler = instance_double(Spree::Payments::HandleWebhook)
      allow(Spree::Payments::HandleWebhook).to receive(:new).and_return(handler)
      expect(handler).to receive(:call).with(
        payment_method: payment_method,
        action: :captured,
        payment_session: payment_session,
        metadata: { 'psp_reference' => 'PSP123' }
      )

      described_class.new.perform(
        payment_method_id: payment_method.id,
        action: 'captured',
        payment_session_id: payment_session.id,
        metadata: { 'psp_reference' => 'PSP123' }
      )
    end

    it 'passes empty metadata when enqueued without it' do
      handler = instance_double(Spree::Payments::HandleWebhook)
      allow(Spree::Payments::HandleWebhook).to receive(:new).and_return(handler)
      expect(handler).to receive(:call).with(hash_including(metadata: {}))

      described_class.new.perform(
        payment_method_id: payment_method.id,
        action: 'captured',
        payment_session_id: payment_session.id
      )
    end

    it 'converts action string to symbol' do
      handler = instance_double(Spree::Payments::HandleWebhook)
      allow(Spree::Payments::HandleWebhook).to receive(:new).and_return(handler)
      expect(handler).to receive(:call).with(
        hash_including(action: :authorized)
      )

      described_class.new.perform(
        payment_method_id: payment_method.id,
        action: 'authorized',
        payment_session_id: payment_session.id
      )
    end
    context 'when the payment method belongs to another store' do
      let(:other_store) { spree_stores(:other) }
      let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 2', store: other_store) }
      let(:order) { Spree::Order.create!(email: 'buyer@example.com', store: other_store, total: 10) }

      it 'handles the webhook in that store' do
        handled_in = nil
        allow_any_instance_of(Spree::Payments::HandleWebhook).to receive(:call) do
          handled_in = Spree::Current.store
          Spree::ServiceModule::Result.new(true, payment_session, nil)
        end

        described_class.perform_now(
          payment_method_id: payment_method.id,
          action: 'captured',
          payment_session_id: payment_session.id
        )

        expect(handled_in).to eq(other_store)
      end
    end
  end

  describe 'queue' do
    it 'uses the payment_webhooks queue' do
      expect(described_class.new.queue_name).to eq(Spree.queues.payment_webhooks.to_s)
    end
  end

  # A delayed debit failed after the session settled: its payment is failed,
  # and the provider is asked to cancel the session so it cannot be paid again.
  context 'when the provider cannot be reached to cancel a session whose payment failed' do
    let(:payment) do
      payment_session.settle_payment!(captured: false)
      payment_session.own_payment
    end

    def perform_job
      described_class.perform_now(payment_method_id: payment_method.id, action: 'failed', payment_session_id: payment_session.id,
                                  metadata: { 'charge_id' => 'ch_123' })
    end

    before do
      payment
      allow_any_instance_of(Spree::PaymentSessions::Bogus).to receive(:refused_payment?).and_return(true)
    end

    it 'fails the payment once and retries the cancel until the provider answers' do
      calls = 0
      # Bogus cancels at the provider by canceling the session.
      allow_any_instance_of(Spree::PaymentSessions::Bogus).to receive(:cancel).and_wrap_original do |original|
        calls += 1
        raise Errno::ECONNRESET if calls == 1

        original.call
      end

      expect { perform_job }.to have_enqueued_job(described_class)
      expect(payment.reload).to be_failed

      expect { perform_job }.not_to(change { order.payments.count })
      expect(calls).to eq(2)
      expect(payment_session.reload.status).to eq('canceled')
    end
  end

  describe 'error handling' do
    it 'discards on ActiveRecord::RecordNotFound' do
      expect {
        described_class.perform_now(
          payment_method_id: 0,
          action: 'captured',
          payment_session_id: payment_session.id
        )
      }.not_to raise_error
    end

    # A workflow can fail with a bare message instead of a coded ResultError.
    it 'raises SettlementFailed when the workflow fails without a code' do
      failed = Spree::ServiceModule::Result.new(false, payment_session, 'Stripe timeout')
      allow_any_instance_of(Spree::Payments::HandleWebhook).to receive(:call).and_return(failed)

      expect {
        described_class.new.perform(
          payment_method_id: payment_method.id,
          action: 'captured',
          payment_session_id: payment_session.id
        )
      }.to raise_error(described_class::SettlementFailed, /Stripe timeout/)
    end

    it 're-enqueues the job when the workflow fails' do
      failed = Spree::ServiceModule::Result.new(
        false, payment_session, Spree::ServiceModule::ResultError.new({ code: 'gateway_error', message: 'Stripe timeout' })
      )
      allow_any_instance_of(Spree::Payments::HandleWebhook).to receive(:call).and_return(failed)

      expect {
        described_class.perform_now(
          payment_method_id: payment_method.id,
          action: 'captured',
          payment_session_id: payment_session.id
        )
      }.to have_enqueued_job(described_class)
    end

    # A cart a gateway took money for is fenced, so a requirement it fails
    # at completion stays failed: retrying only repeats it (SANDBOX-V2-1Y).
    # With no payment recorded there is nothing to return.
    context 'when the cart cannot complete for a reason a retry cannot change and no payment is recorded' do
      before do
        allow_any_instance_of(Spree::Payments::HandleWebhook).to receive(:call).and_return(failed)
        allow(Rails.error).to receive(:report)
      end

      def perform_job
        described_class.perform_now(
          payment_method_id: payment_method.id,
          action: 'captured',
          payment_session_id: payment_session.id
        )
      end

      %w[validation_failed coupon_code_unavailable tax_calculation_refused].each do |code|
        context "with #{code}" do
          let(:failed) do
            Spree::ServiceModule::Result.new(
              false, order, Spree::ServiceModule::ResultError.new({ code: code, message: 'cannot complete' })
            )
          end

          it 'does not retry' do
            expect { perform_job }.not_to have_enqueued_job(described_class)
          end

          it 'reports it once as an unhandled error naming the session and the reason' do
            perform_job

            expect(Rails.error).to have_received(:report).once.with(
              an_instance_of(described_class::CompletionBlocked),
              hash_including(
                handled: false,
                severity: :error,
                source: 'spree.payments.webhook',
                context: hash_including(
                  payment_session_id: payment_session.id,
                  payment_session_external_id: payment_session.external_id,
                  code: code
                )
              )
            )
          end
        end
      end

      context 'with an unmet checkout requirement' do
        let(:requirements) { [{ step: 'cart', field: 'line_items', code: 'line_items_required', message: 'Add an item' }] }
        let(:failed) do
          Spree::ServiceModule::Result.new(
            false, order, Spree::ServiceModule::ResultError.new({ code: 'validation_failed', errors: requirements })
          )
        end

        it 'reports which requirements the cart failed' do
          perform_job

          expect(Rails.error).to have_received(:report).with(
            anything, hash_including(context: hash_including(errors: requirements))
          )
        end
      end
    end

    # The money goes back and the buyer can pay again (SANDBOX-V2-2Q).
    context 'when the cart cannot complete and its payment is recorded' do
      let(:failed) do
        Spree::ServiceModule::Result.new(
          false, order, Spree::ServiceModule::ResultError.new({ code: 'validation_failed', errors: [] })
        )
      end
      let(:return_workflow) { Spree.payment_session_return_payment_workflow }

      before do
        Spree::Payment.create!(
          source: spree_credit_cards(:ready_to_ship),
          order: order,
          payment_method: payment_method,
          response_code: payment_session.external_id,
          amount: order.total,
          status: 'completed'
        )
        allow_any_instance_of(Spree::Payments::HandleWebhook).to receive(:call).and_return(failed)
        allow(Rails.error).to receive(:report)
      end

      def perform_job
        described_class.perform_now(
          payment_method_id: payment_method.id,
          action: 'captured',
          payment_session_id: payment_session.id
        )
      end

      it 'returns the payment, naming why, and reports nothing itself' do
        allow(return_workflow).to receive(:call).and_return(Spree::ServiceModule::Result.new(true, payment_session, nil))

        expect { perform_job }.not_to have_enqueued_job(described_class)
        expect(return_workflow).to have_received(:call).with(
          payment_session: payment_session, reason: 'its cart cannot be completed (validation_failed)'
        )
        expect(Rails.error).not_to have_received(:report)
      end

      it 'retries when returning the payment fails' do
        allow(return_workflow).to receive(:call).and_return(Spree::ServiceModule::Result.new(false, payment_session, 'gateway down'))

        expect { perform_job }.to have_enqueued_job(described_class)
      end

      # Another completion placed the order with this payment meanwhile.
      it 'stops when the payment went to a placed order' do
        allow(return_workflow).to receive(:call).and_return(
          Spree::ServiceModule::Result.new(false, payment_session, Spree::ServiceModule::ResultError.new({ code: 'payment_applied' }))
        )

        expect { perform_job }.not_to have_enqueued_job(described_class)
      end

      it 'raises once the retries are spent' do
        allow(return_workflow).to receive(:call).and_return(Spree::ServiceModule::Result.new(false, payment_session, 'gateway down'))

        expect {
          described_class.new.perform(payment_method_id: payment_method.id, action: 'captured', payment_session_id: payment_session.id)
        }.to raise_error(described_class::ReturnFailed, /returning the payment failed: gateway down/)
      end
    end

    # Stock held by another cart's reservation comes back when the
    # reservation expires, without anyone changing the paid cart.
    context 'when the cart is only out of stock' do
      let(:requirements) { [{ step: 'cart', field: 'line_items', code: 'out_of_stock', message: 'Shirt is out of stock' }] }
      let(:failed) do
        Spree::ServiceModule::Result.new(
          false, order, Spree::ServiceModule::ResultError.new({ code: 'validation_failed', errors: requirements })
        )
      end

      before do
        allow_any_instance_of(Spree::Payments::HandleWebhook).to receive(:call).and_return(failed)
        allow(Rails.error).to receive(:report)
      end

      def perform_job
        described_class.perform_now(
          payment_method_id: payment_method.id,
          action: 'captured',
          payment_session_id: payment_session.id
        )
      end

      it 'retries in five minutes without reporting yet' do
        freeze_time do
          expect { perform_job }.to have_enqueued_job(described_class)

          retry_at = Time.zone.at(ActiveJob::Base.queue_adapter.enqueued_jobs.last[:at])
          expect(retry_at).to be_between(5.minutes.from_now, 6.minutes.from_now) # retry_on adds jitter
        end
        expect(Rails.error).not_to have_received(:report)
      end

      it 'keeps retrying while a reservation under a long store TTL could still hold the stock' do
        allow(Spree::StockReservation).to receive(:ttl_for).and_return(120.minutes)
        payment_session

        travel 90.minutes do
          expect { perform_job }.to have_enqueued_job(described_class)
        end
        expect(Rails.error).not_to have_received(:report)
      end

      # The session waited pending for longer than a reservation lives, then
      # settled: the window starts at settlement, not at the pending wait.
      it 'measures the window from settlement, not from a long pending wait' do
        payment_session.update_column(:updated_at, 2.hours.ago)
        allow_any_instance_of(Spree::Payments::HandleWebhook).to receive(:call) do
          Spree::PaymentSession.where(id: payment_session.id).update_all(status: 'completed', updated_at: Time.current)
          failed
        end

        expect { perform_job }.to have_enqueued_job(described_class)
        expect(Rails.error).not_to have_received(:report)
      end

      it 'does not measure the window from another method\'s payment with the same identifier' do
        other_method = Spree::Gateway::Bogus.create!(name: 'Another Card', store: store)
        Spree::Payment.create!(
          source: spree_credit_cards(:ready_to_ship),
          order: order,
          payment_method: other_method,
          response_code: payment_session.external_id,
          amount: 1,
          created_at: 2.hours.ago
        )

        expect { perform_job }.to have_enqueued_job(described_class)
        expect(Rails.error).not_to have_received(:report)
      end

      it 'reports the charged cart once every reservation that could hold the stock has expired' do
        payment_session

        travel 30.minutes do
          expect { perform_job }.not_to have_enqueued_job(described_class)
        end
        expect(Rails.error).to have_received(:report).once.with(
          an_instance_of(described_class::CompletionBlocked),
          hash_including(handled: false, severity: :error, context: hash_including(code: 'validation_failed'))
        )
      end

      it 'treats a cart that also fails a requirement no retry can meet as blocked' do
        requirements << { step: 'cart', field: 'line_items', code: 'discontinued', message: 'Hat is discontinued' }

        expect { perform_job }.not_to have_enqueued_job(described_class)
        expect(Rails.error).to have_received(:report).once.with(
          an_instance_of(described_class::CompletionBlocked), anything
        )
      end
    end

    %w[completion_in_progress payment_failed tax_provider_unavailable].each do |code|
      it "keeps retrying a #{code} failure, which a later attempt can clear" do
        failed = Spree::ServiceModule::Result.new(
          false, order, Spree::ServiceModule::ResultError.new({ code: code, message: 'try again' })
        )
        allow_any_instance_of(Spree::Payments::HandleWebhook).to receive(:call).and_return(failed)

        expect {
          described_class.perform_now(
            payment_method_id: payment_method.id,
            action: 'captured',
            payment_session_id: payment_session.id
          )
        }.to have_enqueued_job(described_class)
      end
    end

    it 'retries on ActiveRecord::Deadlocked' do
      expect(described_class.rescue_handlers).to include(
        have_attributes(first: 'ActiveRecord::Deadlocked')
      )
    end

    it 'retries on ActiveRecord::LockWaitTimeout' do
      expect(described_class.rescue_handlers).to include(
        have_attributes(first: 'ActiveRecord::LockWaitTimeout')
      )
    end
  end

  describe 'enqueuing' do
    it 'can be enqueued with perform_later' do
      expect {
        described_class.perform_later(
          payment_method_id: payment_method.id,
          action: 'captured',
          payment_session_id: payment_session.id
        )
      }.to have_enqueued_job(described_class)
    end
  end
end
