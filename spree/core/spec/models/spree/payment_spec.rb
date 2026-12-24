require 'spec_helper'

describe Spree::Payment, type: :model do
  use_record_fixtures

  let(:new_record) { Spree::Payment.new(order: spree_orders(:placed), payment_method: spree_payment_methods(:manual), amount: 10) }

  it_behaves_like 'lifecycle events'

  let(:store) { @default_store }
  let(:order) { spree_orders(:empty).tap { |order| order.update!(total: 200) } }
  let(:refund_reason) { Spree::RefundReason.create!(name: 'Refund for return 1') }

  let(:gateway) do
    gateway = store.payment_methods.create!(type: 'Spree::Gateway::Bogus', active: true)
    allow(gateway).to receive_messages source_required: true
    gateway
  end

  let(:avs_code) { 'D' }
  let(:cvv_code) { 'M' }

  let(:card) do
    Spree::CreditCard.create!(
      payment_method: spree_payment_methods(:credit_card),
      name: 'Spree Commerce',
      number: '4111111111111111',
      month: 12,
      year: 1.year.from_now.year,
      verification_value: 123,
      cc_type: 'visa'
    )
  end

  let(:payment) do
    payment = Spree::Payment.new
    payment.source = card
    payment.order = order
    payment.payment_method = gateway
    payment.amount = 5
    payment
  end

  let(:gateway_amount) { Spree::Money.new(payment.amount, currency: payment.currency) }

  let!(:success_response) do
    Spree::PaymentResponse.new(true, '', {},       authorization: '123',
                                                   cvv_result: { code: cvv_code, message: nil },
                                                   avs_result: { code: avs_code })
  end

  let(:failed_response) do
    Spree::PaymentResponse.new(false, '', {}, {})
  end

  before do
    allow(payment).to receive(:payment_method_available_for_order).and_return(nil)
  end

  it_behaves_like 'metadata'

  def unsaved_payment(status)
    Spree::Payment.new(
      order: spree_orders(:placed),
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      amount: 45.75,
      response_code: 'BGS-53',
      status: status
    )
  end

  describe 'Scopes' do
    describe '.valid' do
      subject { Spree::Payment.valid }

      let!(:invalid_payment) do
        Spree::Payment.create!(
          order: spree_orders(:placed),
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          amount: 45.75,
          response_code: 'BGS-1',
          avs_response: 'Y',
          cvv_response_code: 'M',
          cvv_response_message: '',
          status: 'invalid'
        )
      end

      let!(:failed_payment) do
        Spree::Payment.create!(
          order: spree_orders(:other_placed),
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          amount: 45.75,
          response_code: 'BGS-2',
          avs_response: 'Y',
          cvv_response_code: 'M',
          cvv_response_message: '',
          status: 'failed'
        )
      end

      let!(:checkout_payment) do
        Spree::Payment.create!(
          order: spree_orders(:third_placed),
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          amount: 45.75,
          response_code: 'BGS-3',
          avs_response: 'A',
          cvv_response_code: 'M',
          cvv_response_message: '',
          status: 'checkout'
        )
      end

      let!(:completed_payment) do
        Spree::Payment.create!(
          order: spree_orders(:draft),
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          amount: 45.75,
          response_code: 'BGS-50',
          avs_response: 'Y',
          cvv_response_code: 'N',
          cvv_response_message: '',
          status: 'completed'
        )
      end

      it { is_expected.not_to include(invalid_payment) }
      it { is_expected.not_to include(failed_payment) }
      it { is_expected.to     include(checkout_payment) }
      it { is_expected.to     include(completed_payment) }
    end
  end

  describe 'after_initialize :set_amount' do
    subject { payment.amount }

    context 'when associated with an order' do
      let(:order) { spree_orders(:empty).tap { |order| order.update!(payment_total: 10, total: 45) } }
      let(:payment) { described_class.new(order: order) }

      it 'sets the amount to the order total minus the payment total' do
        expect(subject).to eq(order.total - order.payment_total)
      end

      context 'when the amount is already set' do
        let(:payment) { described_class.new(order: order, amount: 10) }

        it 'does not set the amount' do
          expect(subject).to eq(10)
        end
      end
    end

    context 'when not associated with an order' do
      let(:payment) { described_class.new }

      it 'does not set the amount' do
        expect(subject).to eq(0)
      end
    end
  end

  context '.risky' do
    let!(:payment_1) do
      Spree::Payment.create!(
        order: spree_orders(:placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-4',
        avs_response: 'Y',
        cvv_response_code: 'M',
        cvv_response_message: 'Match'
      )
    end
    let!(:payment_2) do
      Spree::Payment.create!(
        order: spree_orders(:other_placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-5',
        avs_response: 'Y',
        cvv_response_code: 'M',
        cvv_response_message: ''
      )
    end
    let!(:payment_3) do
      Spree::Payment.create!(
        order: spree_orders(:third_placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-6',
        avs_response: 'A',
        cvv_response_code: 'M',
        cvv_response_message: 'Match'
      )
    end
    let!(:payment_4) do
      Spree::Payment.create!(
        order: spree_orders(:draft),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-51',
        avs_response: 'Y',
        cvv_response_code: 'N',
        cvv_response_message: 'No Match'
      )
    end

    it 'does not return successful responses' do
      expect(subject.class.risky.to_a).to match_array([payment_3, payment_4])
    end

    context 'when the postal code matched and the street was not checked' do
      let!(:postal_code_only) do
        Spree::Payment.create!(
          order: spree_orders(:other_draft),
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          amount: 45.75,
          response_code: 'BGS-52',
          avs_response: 'P',
          cvv_response_code: 'M'
        )
      end

      it 'is not risky' do
        expect(subject.class.risky).not_to include(postal_code_only)
        expect(postal_code_only.is_avs_risky?).to be(false)
      end
    end
  end

  context '#captured_amount' do
    context 'calculates based on capture events' do
      it 'with 0 capture events' do
        expect(payment.captured_amount).to eq(0)
      end

      it 'with some capture events' do
        payment.save
        payment.capture_events.create!(amount: 2.0)
        payment.capture_events.create!(amount: 3.0)
        expect(payment.captured_amount).to eq(5)
      end
    end
  end

  context '#uncaptured_amount' do
    context 'calculates based on capture events' do
      it 'with 0 capture events' do
        expect(payment.uncaptured_amount).to eq(5.0)
      end

      it 'with some capture events' do
        payment.save
        payment.capture_events.create!(amount: 2.0)
        payment.capture_events.create!(amount: 3.0)
        expect(payment.uncaptured_amount).to eq(0)
      end
    end
  end

  describe 'Validations' do
    context 'when payment source is not required' do
      it 'do not validate source presence' do
        allow_any_instance_of(Spree::PaymentMethod).to receive(:source_required?).and_return(false)

        payment.source = nil
        expect(payment).to be_valid
      end
    end

    context 'with payment source required' do
      it 'validate source presence' do
        payment.source = nil
        expect(payment).not_to be_valid
      end

      context 'when skip_source_requirement is set to true' do
        it 'does not validate source presence' do
          payment.skip_source_requirement = true
          expect(payment).to be_valid
        end
      end
    end

    it 'returns useful error messages when source is invalid' do
      payment.source = Spree::CreditCard.new
      expect(payment).not_to be_valid
      cc_errors = payment.errors['Credit Card']
      expect(cc_errors).to include("Number can't be blank")
      expect(cc_errors).to include('Month is not a number')
      expect(cc_errors).to include('Year is not a number')
      expect(cc_errors).to include("Verification Value can't be blank")
    end

    describe 'amount validation' do
      subject { payment.valid? }

      let(:payment) do
        Spree::Payment.new(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          response_code: 'BGS-7',
          amount: payment_amount,
          order: order
        )
      end

      context 'with an associated order' do
        let(:order) { spree_orders(:empty).tap { |order| order.update!(total: 100) } }

        context 'when the amount is greater than the max amount' do
          let(:payment_amount) { 101 }

          it 'is invalid' do
            subject

            expect(payment).not_to be_valid
            expect(payment.errors.full_messages).to include('Amount is greater than the allowed maximum amount of 100.0')
          end
        end

        context 'when the amount is less than the max amount' do
          let(:payment_amount) { 99 }

          it { is_expected.to be(true) }
        end

        # Money a gateway already took is recorded so it can be returned.
        context 'when recording money a gateway already took' do
          let(:payment_amount) { 101 }

          it 'accepts more than the order owes' do
            payment.skip_amount_limit = true

            expect(payment).to be_valid
          end
        end
      end
    end
  end

  describe '#mark_unapplied!' do
    let(:payment) do
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-8',
        order: order,
        amount: 10,
        metadata: { 'adyen_psp_reference' => 'PSP1' }
      )
    end

    it 'marks the payment, keeping its other metadata' do
      expect(payment).not_to be_unapplied

      payment.mark_unapplied!

      expect(payment.reload).to be_unapplied
      expect(payment.metadata['adyen_psp_reference']).to eq('PSP1')
    end
  end

  describe 'Callbacks' do
    # events: true — the order learns about payment changes through events
    # now, not an after_save callback, and they are disabled by default in
    # the test environment.
    describe 'keeping the order in step', events: true do
      let(:payment) do
        Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          amount: 45.75,
          response_code: 'BGS-9',
          order: order,
          status: 'completed'
        )
      end

      context 'when destroying completed payment' do
        it 'updates the order' do
          expect { payment.destroy }.to change { order.reload.payment_total }.by(-payment.amount)
        end
      end

      context 'when voiding a payment' do
        it 'updates the order' do
          expect { payment.void! }.to change { order.reload.payment_total }.by(-payment.amount)
        end
      end
    end

    describe 'invalidating earlier payments' do
      let(:check_method) { Spree::PaymentMethod::Check.create!(name: 'Check 1', store: store) }

      context 'on a cart' do
        let(:cart) { spree_carts(:filled) }

        it 'invalidates the payment the new one replaces' do
          replaced = Spree::Payment.create!(
            source: spree_credit_cards(:ready_to_ship),
            response_code: 'BGS-10',
            cart: cart,
            order: nil,
            payment_method: check_method,
            amount: 10
          )
          Spree::Payment.create!(
            source: spree_credit_cards(:ready_to_ship),
            response_code: 'BGS-11',
            cart: cart,
            order: nil,
            payment_method: check_method,
            amount: 10
          )

          expect(replaced.reload.status).to eq('invalid')
        end
      end

      context 'on an order' do
        it "leaves the order's other unprocessed payments live" do
          first = Spree::Payment.create!(
            source: spree_credit_cards(:ready_to_ship),
            response_code: 'BGS-12',
            order: order,
            payment_method: check_method,
            amount: 40
          )
          Spree::Payment.create!(
            source: spree_credit_cards(:ready_to_ship),
            response_code: 'BGS-13',
            order: order,
            payment_method: check_method,
            amount: 10
          )

          expect(first.reload.status).to eq('checkout')
        end
      end
    end

    describe '#create_payment_profile' do
      context 'when payment method supports profiles' do
        context 'when source is a credit card' do
          let(:source) do
            Spree::CreditCard.create!(
              payment_method: spree_payment_methods(:credit_card),
              name: 'Spree Commerce',
              number: '4111111111111111',
              month: 12,
              year: 1.year.from_now.year,
              verification_value: 123,
              cc_type: 'visa'
            )
          end
          let(:payment) do
            Spree::Payment.create!(
              order: spree_orders(:placed),
              payment_method: spree_payment_methods(:credit_card),
              amount: 45.75,
              response_code: 'BGS-14',
              source: source
            )
          end

          it 'creates a payment profile' do
            expect { payment.create_payment_profile }.to change { source.gateway_customer_profile_id }.from(nil).to(/BGS-/)
          end
        end

        context 'when source is not a credit card' do
          let(:user) { spree_customers(:jane) }
          let(:order) { spree_orders(:empty).tap { |order| order.update!(customer: user, total: 100) } }
          let(:gateway) { Spree::Gateway::CustomPaymentSourceMethod.create!(name: 'Custom 1') }
          let(:source) { Spree::PaymentSource.create!(customer: user, payment_method: gateway) }
          let(:payment) { Spree::Payment.create!(order: order, source: source, amount: 100, payment_method: gateway) }

          it 'creates a payment profile' do
            expect { payment.create_payment_profile }.to change { source.gateway_customer_profile_id }.from(nil).to("CUSTOMER-#{user.id}")
          end
        end
      end
    end
  end

  # Regression test for https://github.com/spree/spree/pull/2224
  context 'failure' do
    it 'transitions to failed from pending state' do
      payment.status = 'pending'
      payment.failure
      expect(payment.status).to eql('failed')
    end

    it 'transitions to failed from processing state' do
      payment.status = 'processing'
      payment.failure
      expect(payment.status).to eql('failed')
    end
  end

  context 'invalidate' do
    it 'moves from checkout to invalid' do
      payment.status = 'checkout'
      payment.invalidate!
      expect(payment.status).to eq('invalid')
    end
  end

  context 'processing' do
    before { allow(Spree::Deprecation).to receive(:warn) }

    describe '#process!' do
      it 'purchases when the method charges at checkout' do
        payment.payment_method.capture_method = 'checkout'
        payment.process!
        expect(payment).to be_completed
        expect(Spree::Deprecation).to have_received(:warn).with(/Payment#process! is deprecated/)
      end

      # Regression test for #4598
      it 'allows payments with a gateway_customer_profile_id' do
        allow(payment.source).to receive_messages gateway_customer_profile_id: 'customer_1'
        expect(payment.payment_method).to receive(:supports?).with(payment.source).and_return(false)
        expect(payment).to receive(:started_processing!)
        payment.process!
      end

      # Another regression test for #4598
      it 'allows payments with a gateway_payment_profile_id' do
        allow(payment.source).to receive_messages gateway_payment_profile_id: 'customer_1'
        expect(payment.payment_method).to receive(:supports?).with(payment.source).and_return(false)
        expect(payment).to receive(:started_processing!)
        payment.process!
      end
    end

    describe '#authorize!' do
      it 'calls authorize on the gateway with the payment amount' do
        expect(payment.payment_method).to receive(:authorize).with(gateway_amount,
                                                                   card,
                                                                   anything).and_return(success_response)
        payment.authorize!
        expect(Spree::Deprecation).to have_received(:warn).with(/Payment#authorize! is deprecated/)
      end

      it 'calls authorize on the gateway with the currency code' do
        allow(payment).to receive_messages currency: 'GBP'
        expect(payment.payment_method).to receive(:authorize).with(gateway_amount,
                                                                   card,
                                                                   hash_including(currency: 'GBP')).and_return(success_response)
        payment.authorize!
      end

      context 'if successful' do
        before do
          expect(payment.payment_method).to receive(:authorize).with(gateway_amount,
                                                                     card,
                                                                     anything).and_return(success_response)
        end

        it 'stores the response_code, avs_response and cvv_response fields' do
          payment.authorize!
          expect(payment.response_code).to eq('123')
          expect(payment.avs_response).to eq(avs_code)
          expect(payment.cvv_response_code).to eq(cvv_code)
          expect(payment.cvv_response_message).to be_nil
        end
      end

      context 'if unsuccessful' do
        context 'when response is returned from gateway' do
          it 'marks payment as failed' do
            allow(gateway).to receive(:authorize).and_return(failed_response)
            expect do
              payment.authorize!
            end.to raise_error(Spree::Core::GatewayError)
            expect(payment.reload).to be_failed
          end
        end

        context 'when there is an error connecting to the gateway' do
          let(:connection_error_message) { 'gateway_error' }
          let(:connection_error) { Spree::PaymentConnectionError.new(connection_error_message) }

          before { allow(gateway).to receive(:authorize).and_raise(connection_error) }

          it 'raises Spree::Core::GatewayError and marks payment as failed' do
            expect(payment).to receive(:failure!)
            expect(payment).not_to receive(:pend!)
            expect { payment.authorize! }.to raise_error(Spree::Core::GatewayError)
          end
        end
      end
    end

    describe 'gateway instrumentation' do
      def capture_gateway_notifications
        events = []
        subscriber = ActiveSupport::Notifications.subscribe('gateway.spree_payments') do |*, payload|
          events << payload
        end
        yield
        events
      ensure
        ActiveSupport::Notifications.unsubscribe(subscriber)
      end

      it 'instruments the purchase gateway call as gateway.spree_payments' do
        allow(gateway).to receive(:purchase).and_return(success_response)

        notifications = capture_gateway_notifications do
          Spree.payment_process_workflow.call(payment: payment, action: :purchase)
        end

        expect(notifications.sole).to include(action: 'purchase', payment_method_type: 'Spree::Gateway::Bogus')
      end

      it 'instruments the capture gateway call' do
        payment.status = 'pending'
        payment.response_code = "BGS-#{SecureRandom.hex(6)}"
        allow(gateway).to receive(:capture).and_return(success_response)

        notifications = capture_gateway_notifications { Spree.payment_capture_workflow.call(payment: payment) }

        expect(notifications.sole).to include(action: 'capture', payment_method_type: 'Spree::Gateway::Bogus')
      end
    end

    describe '#purchase!' do
      it 'calls purchase on the gateway with the payment amount' do
        expect(gateway).to receive(:purchase).with(gateway_amount, card, anything).and_return(success_response)
        payment.purchase!
        expect(Spree::Deprecation).to have_received(:warn).with(/Payment#purchase! is deprecated/)
      end

      context 'if successful' do
        before do
          expect(payment.payment_method).to receive(:purchase).with(gateway_amount,
                                                                    card,
                                                                    anything).and_return(success_response)
        end

        it 'stores the response_code and avs_response' do
          payment.purchase!
          expect(payment.response_code).to eq('123')
          expect(payment.avs_response).to eq(avs_code)
        end

        it 'clears the kind an earlier failed attempt recorded' do
          payment.failure_kind = 'declined'
          payment.purchase!
          expect(payment.failure_kind).to be_nil
        end
      end

      context 'if unsuccessful' do
        context 'when response is returned from gateway' do
          before do
            allow(gateway).to receive(:purchase).and_return(failed_response)
          end

          it 'makes payment failed' do
            expect { payment.purchase! }.to raise_error(Spree::Core::GatewayError)
            expect(payment.reload).to be_failed
          end

          it 'records why the charge failed' do
            allow(gateway).to receive(:purchase).and_return(Spree::PaymentResponse.new(false, '', {}, failure_kind: :source_invalid))
            expect { payment.purchase! }.to raise_error(Spree::Core::GatewayError)
            expect(payment.reload.failure_kind).to eq('source_invalid')
          end

          it 'records a decline for a response that predates failure kinds' do
            allow(gateway).to receive(:purchase).and_return(double(success?: false, outcome_unknown?: false, message: 'No', params: {}))
            expect { payment.purchase! }.to raise_error(Spree::Core::GatewayError)
            expect(payment.reload).to be_failed
            expect(payment.failure_kind).to eq('declined')
          end

          it 'defaults the recorded kind to declined' do
            expect { payment.purchase! }.to raise_error(Spree::Core::GatewayError)
            expect(payment.reload.failure_kind).to eq('declined')
          end

          it 'does not log a capture event' do
            expect { payment.purchase! }.to raise_error(Spree::Core::GatewayError)
            expect(payment.capture_events.count).to eq(0)
          end
        end

        context 'when there is an error connecting to the gateway' do
          let(:connection_error_message) { 'gateway_error' }
          let(:connection_error) { Spree::PaymentConnectionError.new(connection_error_message) }

          before { allow(gateway).to receive(:purchase).and_raise(connection_error) }

          it 'raises Spree::Core::GatewayError and marks payment as failed' do
            expect(payment).to receive(:failure!)
            expect(payment).not_to receive(:pend!)
            expect { payment.purchase! }.to raise_error(Spree::Core::GatewayError)
          end

          it 'records the failure as a processing error, replacing an earlier kind' do
            payment.failure_kind = 'source_invalid'
            expect { payment.purchase! }.to raise_error(Spree::Core::GatewayError)
            expect(payment.reload.failure_kind).to eq('processing_error')
          end
        end
      end
    end

    describe '#confirm!' do
      subject(:confirm!) { payment.confirm! }

      before do
        gateway.update!(capture_method: capture_method)
      end

      context 'for automatically captured payments' do
        let(:capture_method) { 'checkout' }

        it 'makes the payment complete' do
          confirm!
          expect(payment.reload).to be_completed
        end

        it 'logs a capture event' do
          confirm!

          expect(payment.reload.capture_events.count).to eq(1)
          expect(payment.capture_events.first.amount).to eq(payment.amount)
        end

        context 'when payment is already completed' do
          before do
            payment.complete!
            payment.capture_events.create!(amount: payment.amount)
          end

          it 'keeps the payment completed' do
            confirm!
            expect(payment.reload).to be_completed
          end

          it 'does not log a duplicated capture event' do
            expect { confirm! }.not_to change(Spree::PaymentCaptureEvent, :count)
            expect(payment.reload.capture_events.count).to eq(1)
          end
        end
      end

      context 'for manually captured payments' do
        let(:capture_method) { 'manual' }

        it 'makes the payment pending' do
          confirm!
          expect(payment.reload).to be_pending
        end

        context 'when payment is already pending' do
          before do
            payment.pend!
          end

          it 'keeps the payment pending' do
            confirm!
            expect(payment.reload).to be_pending
          end
        end
      end

      # The caller reporting actual gateway state overrides the method's
      # capture timing in both directions.
      context 'when the funds are captured on a manual-capture method' do
        let(:capture_method) { 'manual' }

        it 'completes the payment with a capture event' do
          payment.confirm!(captured: true)

          expect(payment.reload).to be_completed
          expect(payment.capture_events.count).to eq(1)
        end
      end

      context 'when the funds are not captured on a checkout-capture method' do
        let(:capture_method) { 'checkout' }

        it 'pends the payment' do
          payment.confirm!(captured: false)

          expect(payment.reload).to be_pending
          expect(payment.capture_events).to be_empty
        end
      end
    end

    describe 'risk codes from the source (before_create)' do
      before do
        allow(gateway).to receive(:risk_codes_for).with(card).and_return(
          avs_response: 'A', cvv_response_code: 'N'
        )
      end

      it 'asks the payment method for risk codes at creation' do
        payment.save!

        expect(payment.avs_response).to eq('A')
        expect(payment.cvv_response_code).to eq('N')
      end

      it 'never overwrites codes the gateway response already set' do
        payment.avs_response = 'Y'
        payment.cvv_response_code = 'M'
        payment.save!

        expect(payment.avs_response).to eq('Y')
        expect(payment.cvv_response_code).to eq('M')
      end

      it 'does not ask again on later saves' do
        payment.save!
        expect(gateway).not_to receive(:risk_codes_for)

        payment.update!(amount: 4)
      end
    end

    describe '#capture!' do
      context 'when payment is pending' do
        before do
          payment.amount = 100
          payment.status = 'pending'
          payment.response_code = "BGS-#{SecureRandom.hex(6)}"
        end

        context 'if successful' do
          it 'records the capture under the owner row lock' do
            expect(payment.payment_method).to receive(:capture).and_return(success_response)
            # Twice: the claim checks what is owed under the lock, then the
            # capture is recorded under it.
            expect(payment.owner).to receive(:with_lock).twice.and_call_original

            payment.capture!
            expect(Spree::Deprecation).to have_received(:warn).with(/Payment#capture! is deprecated/)
          end

          it 'records nothing when another caller already completed the payment' do
            # Simulates the concurrent winner committing between the gateway
            # call and the bookkeeping lock.
            expect(payment.payment_method).to receive(:capture) do
              Spree::Payment.where(id: payment.id).update_all(status: 'completed')
              success_response
            end

            expect { payment.capture! }.not_to change { payment.capture_events.count }
          end

          context 'for partial amount' do
            let(:capture_amount) { payment.amount - 1 }

            before do
              allow_any_instance_of(Spree::Payment).to receive(:payment_method_available_for_order).and_return(nil)
              expect(payment.payment_method).to receive(:capture)
                .with(Spree::Money.new(capture_amount, currency: payment.currency), payment.response_code, anything)
                .and_return(success_response)
            end

            it 'makes payment complete & create pending payment for remaining amount' do
              expect(payment).to receive(:complete!)
              payment.capture!(capture_amount)
              order = payment.order
              payments = order.payments

              expect(payments.size).to eq 2
              expect(payments.pending.first.amount).to eq 1
              # Payment stays processing for spec because of receive(:complete!) stub.
              expect(payments.processing.first.amount).to eq(capture_amount)
              expect(payments.processing.first.source).to eq(payments.pending.first.source)
            end
          end
        end

        context 'if unsuccessful' do
          context 'when there is an error connecting to the gateway' do
            let(:connection_error_message) { 'gateway_error' }
            let(:connection_error) { Spree::PaymentConnectionError.new(connection_error_message) }

            before { allow(gateway).to receive(:capture).and_raise(connection_error) }

            it 'raises Spree::Core::GatewayError and marks payment as failed' do
              expect(payment).to receive(:failure!)
              expect(payment).not_to receive(:pend!)
              expect { payment.capture! }.to raise_error(Spree::Core::GatewayError)
            end
          end
        end
      end
    end

    describe '#void_transaction!' do
      before do
        payment.response_code = '123'
        payment.status = 'pending'
      end

      context 'if successful' do
        it 'updates the response_code with the authorization from the gateway' do
          # Change it to something different
          payment.response_code = 'abc'
          payment.void_transaction!
          expect(payment.response_code).to start_with('void-BGS-')
          expect(Spree::Deprecation).to have_received(:warn).with(/Payment#void_transaction! is deprecated/)
        end
      end

      context 'if unsuccessful' do
        context 'when there is an error connecting to the gateway' do
          let(:connection_error_message) { 'gateway_error' }
          let(:connection_error) { Spree::PaymentConnectionError.new(connection_error_message) }

          before { allow(gateway).to receive(:void).and_raise(connection_error) }

          it 'raises Spree::Core::GatewayError and marks payment as failed' do
            expect(payment).to receive(:failure!)
            expect(payment).not_to receive(:pend!)
            expect { payment.void_transaction! }.to raise_error(Spree::Core::GatewayError)
          end
        end
      end
    end
  end

  context 'with source optional' do
    before { allow(Spree::Deprecation).to receive(:warn) }

    context 'when payment method does not require source' do
      let(:check_payment_method) do
        Spree::PaymentMethod::Check.create!(
          name: 'Check 2',
          store: order.store,
          capture_method: 'manual'
        )
      end

      before do
        payment.source = nil
        payment.payment_method = check_payment_method
      end

      it 'processes successfully and transitions to pending' do
        expect { payment.process! }.not_to raise_error
        expect(payment.status).to eq('pending')
      end

      context 'with auto capture' do
        let(:check_payment_method) do
          Spree::PaymentMethod::Check.create!(
            name: 'Check 3',
            store: order.store,
            capture_method: 'checkout'
          )
        end

        it 'processes successfully and transitions to completed' do
          expect { payment.process! }.not_to raise_error
          expect(payment.status).to eq('completed')
        end
      end
    end
  end

  describe '#can_void?' do
    let(:payment) { unsaved_payment('completed') }

    it 'is true for a completed payment by default' do
      expect(payment.can_void?).to be true
    end

    it 'is false when the payment method cannot void the payment' do
      allow(payment.payment_method).to receive(:can_void?).with(payment).and_return(false)

      expect(payment.can_void?).to be false
    end

    it 'is false for a failed payment whatever the payment method says' do
      payment.status = 'failed'

      expect(payment.can_void?).to be false
    end
  end

  describe '#can_capture?' do
    it 'is true for a checkout or pending payment and false for a completed one' do
      expect(unsaved_payment('checkout').can_capture?).to be true
      expect(unsaved_payment('pending').can_capture?).to be true
      expect(unsaved_payment('completed').can_capture?).to be false
    end

    it 'is false when the payment method refuses' do
      payment = unsaved_payment('pending')
      allow(payment.payment_method).to receive(:can_capture?).with(payment).and_return(false)

      expect(payment.can_capture?).to be false
    end
  end

  describe '#can_authorize? and #can_capture? on a saved-card payment' do
    let(:saved_card) do
      Spree::CreditCard.create!(
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa',
        payment_method: gateway
      )
    end
    let(:failed_payment) do
      Spree::Payment.create!(
        amount: 45.75,
        order: order,
        payment_method: gateway,
        source: saved_card,
        status: 'failed',
        response_code: nil
      )
    end

    it 'offers both for a payment never authorized, declined or not charged yet' do
      expect(failed_payment.can_authorize?).to be true
      expect(failed_payment.can_capture?).to be true

      failed_payment.status = 'checkout'
      expect(failed_payment.can_authorize?).to be true
    end

    it 'offers only capture once the payment is authorized' do
      failed_payment.status = 'pending'

      expect(failed_payment.can_authorize?).to be false
      expect(failed_payment.can_capture?).to be true
    end

    it 'offers only capture again when its capture failed' do
      Spree::PaymentCaptureEvent.create!(payment: failed_payment, amount: 10, status: 'failed')

      expect(failed_payment.reload.can_authorize?).to be false
      expect(failed_payment.can_capture?).to be true
    end

    it 'offers neither once the card was removed' do
      saved_card.update_columns(deleted_at: Time.current)

      expect(failed_payment.reload.can_authorize?).to be false
      expect(failed_payment.can_capture?).to be false
    end

    it 'offers neither for a method that cannot charge a saved card with no buyer present' do
      allow(gateway).to receive(:unattended_payments_supported?).and_return(false)

      expect(failed_payment.can_authorize?).to be false
      expect(failed_payment.can_capture?).to be false
    end

    it 'offers neither for a declined payment a checkout session backs, which the shopper pays again' do
      session = Spree::PaymentSessions::Bogus.create!(order: order, payment_method: gateway, amount: 200, external_id: 'bogus_1')
      failed_payment.update_columns(response_code: session.external_id)

      expect(failed_payment.reload.can_authorize?).to be false
      expect(failed_payment.can_capture?).to be false
    end
  end

  describe '#started_processing!' do
    it "clears the last attempt's failure reason" do
      payment = Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-16',
        order: order,
        status: 'failed',
        failure_kind: 'incorrect_cvc'
      )

      expect(payment.started_processing!).to be true
      expect(payment.failure_kind).to be_nil
      expect(payment.reload).to have_attributes(status: 'processing', failure_kind: nil)
    end
  end

  describe 'a requested payment' do
    let(:requested_payment) do
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-17',
        order: order,
        status: 'requested'
      )
    end

    it 'cannot be claimed, voided or captured' do
      expect { requested_payment.started_processing! }.to raise_error(Spree::Core::GatewayError, /requested/)
      expect(requested_payment.can_void?).to be false
      expect(requested_payment.can_capture?).to be false
    end

    describe '#requested_action' do
      it 'is capture when a capture event waits on the provider' do
        Spree::PaymentCaptureEvent.create!(payment: requested_payment, amount: 10, status: 'requested')

        expect(requested_payment.requested_action).to eq('capture')
      end

      it 'is void when no capture event waits' do
        Spree::PaymentCaptureEvent.create!(payment: requested_payment, amount: 10)

        expect(requested_payment.requested_action).to eq('void')
      end

      it 'reads preloaded capture events without a query' do
        Spree::PaymentCaptureEvent.create!(payment: requested_payment, amount: 10, status: 'requested')
        loaded = Spree::Payment.includes(:capture_events).find(requested_payment.id)

        expect(loaded.capture_events).not_to receive(:requested)
        expect(loaded.requested_action).to eq('capture')
      end

      it 'is nil for a payment that is not requested' do
        expect(unsaved_payment('pending').requested_action).to be_nil
      end
    end
  end

  describe '#cancel!' do
    let(:bogus) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1', store: store) }
    let(:uncaptured) do
      Spree::Payment.create!(
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-18',
        order: order,
        payment_method: bogus,
        status: 'pending'
      )
    end
    let(:captured) do
      Spree::Payment.create!(
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-19',
        order: order,
        payment_method: bogus,
        status: 'completed'
      )
    end

    context 'when the provider answers at once' do
      it 'voids the payment' do
        uncaptured.cancel!

        expect(uncaptured.reload).to be_void
      end
    end

    context 'when the provider answers later' do
      before { bogus.update!(preferred_requested_mode: true) }

      it 'leaves an uncaptured payment requested, waiting on the void' do
        expect(uncaptured).to receive(:publish_event).with('payment.void_requested')

        uncaptured.cancel!

        expect(uncaptured.reload).to be_requested
      end

      # A provider answers this only after recording the refund its outcome settles.
      it 'keeps a completed payment completed' do
        allow(captured.payment_method).to receive(:cancel).and_return(Spree::PaymentResponse.new(true, 'Refund requested', {}, requested: true))

        captured.cancel!

        expect(captured.reload).to be_completed
      end
    end

    it 'keeps why the gateway refused to settle the payment, and still raises' do
      allow(captured.payment_method).to receive(:cancel).and_return(Spree::PaymentResponse.new(false, 'Charge already refunded'))

      expect { captured.cancel! }.to raise_error(Spree::Core::GatewayError, 'Charge already refunded')
      expect(captured.reload.gateway_processing_error_messages).to eq(['Charge already refunded'])
    end
  end

  describe '#request_void!' do
    it 'waits on the void of an authorized payment' do
      payment = Spree::Payment.create!(
        order: spree_orders(:placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-20',
        status: 'pending'
      )
      expect(payment).to receive(:publish_event).with('payment.void_requested')

      expect(payment.request_void!).to be(true)
      expect(payment.reload).to be_requested
    end

    it 'leaves a payment already void as it is, so a late answer cannot reopen it' do
      payment = Spree::Payment.create!(
        order: spree_orders(:placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-21',
        status: 'void'
      )
      expect(payment).not_to receive(:publish_event)

      expect(payment.request_void!).to be(false)
      expect(payment.reload).to be_void
    end
  end

  describe 'money waiting on the provider' do
    let(:settled) do
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-22',
        order: order,
        amount: 100,
        status: 'completed'
      )
    end

    it 'counts completed and empty capture events as captured, not requested or failed ones' do
      Spree::PaymentCaptureEvent.create!(payment: settled, amount: 40)
      Spree::PaymentCaptureEvent.create!(payment: settled, amount: 10).update_column(:status, nil)
      Spree::PaymentCaptureEvent.create!(payment: settled, amount: 30, status: 'requested')
      Spree::PaymentCaptureEvent.create!(payment: settled, amount: 20, status: 'failed')

      expect(settled.captured_amount).to eq(50)
    end

    it 'reserves the balance of a requested refund and releases a failed one' do
      Spree::Refund.create!(
        transaction_id: 'refund-1',
        reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
        status: 'requested',
        payment: settled,
        amount: 30
      )
      Spree::Refund.create!(
        transaction_id: 'refund-2',
        reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
        status: 'failed',
        failure_reason: 'Refused by the provider',
        payment: settled,
        amount: 20
      )

      expect(settled.credit_allowed).to eq(70)
    end
  end

  describe '#credit_allowed' do
    # Regression test for #4403 & #4407
    it 'is the difference between offsets total and payment amount' do
      payment.amount = 100
      allow(payment).to receive(:offsets_total).and_return(0)
      expect(payment.credit_allowed).to eq(100)
      allow(payment).to receive(:offsets_total).and_return(-80)
      expect(payment.credit_allowed).to eq(20)
    end
  end

  describe '#save' do
    context 'captured payments', events: true do
      it 'update order payment total' do
        payment = Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          amount: 45.75,
          response_code: 'BGS-23',
          order: order,
          status: 'completed'
        )
        expect(order.reload.payment_total).to eq payment.amount
      end
    end

    context 'not completed payments' do
      it "doesn't update order payment total" do
        expect do
          Spree::Payment.create(amount: 100, order: order)
        end.not_to change(order, :payment_total)
      end
    end

    context 'when the payment was completed but now void' do
      let(:payment) do
        Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          response_code: 'BGS-24',
          order: order,
          amount: 100,
          status: 'completed'
        )
      end

      it 'updates order payment total' do
        payment.void!
        expect(order.reload.payment_total).to eq 0
      end
    end

    context 'completed orders' do
      before { allow(order).to receive_messages completed?: true }

      it 'recomputes totals and statuses' do
        expect { Spree::Payment.create(amount: 100, order: order, payment_method: gateway, source: card) }
          .to change { order.reload.updated_at }
      end
    end

    context 'when profiles are supported' do
      before do
        allow(gateway).to receive_messages payment_profiles_supported?: true
        allow(payment.source).to receive_messages has_payment_profile?: false
      end

      it 'never creates the profile from the save itself' do
        expect(gateway).not_to receive(:create_profile)

        Spree::Payment.create(
          amount: 100,
          order: order,
          source: card,
          payment_method: gateway
        )
      end

      context 'when there is an error connecting to the gateway' do
        it 'calls gateway_error' do
          connection_error = Spree::PaymentConnectionError.new('gateway_error')
          expect(gateway).to receive(:create_profile).and_raise(connection_error)

          saved_payment = Spree::Payment.create(
            amount: 100,
            order: order,
            source: card,
            payment_method: gateway
          )

          expect { saved_payment.create_payment_profile }.to raise_error(Spree::Core::GatewayError)
        end
      end

      context 'with an invalidated payment attempt' do
        it 'does not try to create a profile' do
          saved_payment = Spree::Payment.create!(
            amount: 100,
            order: order,
            source: card,
            payment_method: gateway
          )
          saved_payment.invalidate!

          expect(gateway).not_to receive(:create_profile)
          saved_payment.create_payment_profile
        end
      end

      context 'when successfully connecting to the gateway' do
        it 'creates a payment profile' do
          expect(gateway).to receive :create_profile

          Spree::Payment.create(
            amount: 100,
            order: order,
            source: card,
            payment_method: gateway
          ).create_payment_profile
        end
      end
    end
  end

  describe '#build_source' do
    let(:params) do
      {
        amount: 100,
        payment_method: gateway,
        source_attributes: {
          expiry: '01 / 99',
          number: '1234567890123',
          verification_value: '123',
          name: 'Spree Commerce'
        }
      }
    end

    it "builds the payment's source" do
      payment = Spree::Payment.new(params.merge(order: order))
      expect(payment).to be_valid
      expect(payment.source).not_to be_nil
    end

    it 'assigns user and gateway to payment source' do
      order = spree_orders(:empty)
      source = order.payments.new(params).source

      expect(source.user_id).to eq order.customer_id
      expect(source.payment_method_id).to eq gateway.id
    end

    it 'errors when payment source not valid' do
      params = { amount: 100, payment_method: gateway,
                 source_attributes: { expiry: '1 / 12' } }

      payment = Spree::Payment.new(params)
      expect(payment).not_to be_valid
      expect(payment.source).not_to be_nil
      expect(payment.source.errors.messages[:name]).to be_present
      expect(payment.source.errors).not_to be_empty
      expect(payment.source.errors.messages[:verification_value]).to be_present
    end

    it 'does not build a new source when duplicating the model with source_attributes set' do
      payment = Spree::Payment.create!(
        order: spree_orders(:placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-25'
      )
      payment.source_attributes = params[:source_attributes]
      expect { payment.dup }.not_to change { payment.source }
    end

    context 'existing card' do
      let!(:credit_card) do
        Spree::CreditCard.create!(
          name: 'Spree Commerce',
          month: 12,
          year: 1.year.from_now.year,
          verification_value: 123,
          cc_type: 'visa',
          number: '4111111111111112',
          customer: order.customer,
          payment_method: gateway,
          gateway_customer_profile_id: 'BGS-1234567890'
        )
      end

      let(:params) do
        {
          amount: 100,
          order: order,
          payment_method: gateway,
          source_attributes: {
            id: credit_card.id
          }
        }
      end

      it 'assigns the existing card' do
        payment = Spree::Payment.new(params)
        expect(payment.source).to eq(credit_card)
        expect(payment.source.gateway_customer_profile_id).to eq('BGS-1234567890')
      end
    end
  end

  # Regression test for #2216
  describe '#gateway_options' do
    before { allow(order).to receive_messages(last_ip_address: '192.168.1.1') }

    it 'contains an IP' do
      expect(payment.gateway_options[:ip]).to eq(order.last_ip_address)
    end

    it 'contains the email address from a persisted order' do
      # Sets the payment's order to a different Ruby object entirely
      payment.order = Spree::Order.find(payment.order_id)
      email = 'foo@example.com'
      order.update(email: email)
      expect(payment.gateway_options[:email]).to eq(email)
    end
  end

  describe '#amount=' do
    before do
      subject.amount = amount
    end

    context 'when the amount is a string' do
      context 'amount is a decimal' do
        let(:amount) { '2.99' }

        it '#amount' do
          expect(subject.amount).to eql(BigDecimal('2.99'))
        end
      end

      context 'amount is an integer' do
        let(:amount) { '2' }

        it '#amount' do
          expect(subject.amount).to eql(BigDecimal('2.0'))
        end
      end

      context 'amount contains a negative sign' do
        let(:amount) { '-2.99' }

        it '#amount' do
          expect(subject.amount).to eql(BigDecimal('-2.99'))
        end
      end

      context 'amount is not a number' do
        let(:amount) { nil }

        it 'is refused instead of being read as zero' do
          expect { subject.amount = 'invalid' }.to raise_error(Spree::Money::InvalidFormat)
        end
      end

      context 'amount is an empty string' do
        let(:amount) { '' }

        it '#amount' do
          expect(subject.amount).to be_nil
        end
      end
    end

    context 'when the amount is a number' do
      let(:amount) { 1.55 }

      it '#amount' do
        expect(subject.amount).to eql(BigDecimal('1.55'))
      end
    end

    context 'when the locale writes a comma decimal' do
      let(:amount) { '49.50' }

      it 'stores a canonical decimal exactly' do
        I18n.with_locale(:nl) { subject.amount = amount }
        expect(subject.amount).to eql(BigDecimal('49.50'))
      end
    end
  end

  describe 'is_avs_risky?' do
    it 'returns false if avs_response included in NON_RISKY_AVS_CODES' do
      ('A'..'Z').reject { |x| subject.class::RISKY_AVS_CODES.include?(x) }.to_a.each do |char|
        payment.update_attribute(:avs_response, char)
        expect(payment.is_avs_risky?).to eq false
      end
    end

    it 'returns false if avs_response.blank?' do
      payment.update_attribute(:avs_response, nil)
      expect(payment.is_avs_risky?).to eq false
      payment.update_attribute(:avs_response, '')
      expect(payment.is_avs_risky?).to eq false
    end

    it 'returns true if avs_response in RISKY_AVS_CODES' do
      # should use avs_response_code helper
      ('A'..'Z').reject { |x| subject.class::NON_RISKY_AVS_CODES.include?(x) }.to_a.each do |char|
        payment.update_attribute(:avs_response, char)
        expect(payment.is_avs_risky?).to eq true
      end
    end
  end

  describe '#handle_response' do
    let(:response_without_checks) { Spree::PaymentResponse.new(true, '', {}, authorization: '456') }

    before do
      payment.update!(avs_response: 'P', cvv_response_code: 'M', cvv_response_message: 'Match')
      allow(payment).to receive(:complete!)
    end

    it 'keeps the earlier check results when the response has none, as a capture does' do
      payment.handle_response(response_without_checks, :complete)

      expect(payment.reload).to have_attributes(response_code: '456', avs_response: 'P', cvv_response_code: 'M', cvv_response_message: 'Match')
    end

    it 'records the check results a response carries' do
      payment.handle_response(success_response, :complete)

      expect(payment.reload).to have_attributes(avs_response: avs_code, cvv_response_code: cvv_code, cvv_response_message: nil)
    end
  end

  describe 'is_cvv_risky?' do
    it "returns false if cvv_response_code == 'M'" do
      payment.update_attribute(:cvv_response_code, 'M')
      expect(payment.is_cvv_risky?).to eq(false)
    end

    it 'returns false if cvv_response_code == nil' do
      payment.update_attribute(:cvv_response_code, nil)
      expect(payment.is_cvv_risky?).to eq(false)
    end

    it "returns false if cvv_response_message == ''" do
      payment.update_attribute(:cvv_response_message, '')
      expect(payment.is_cvv_risky?).to eq(false)
    end

    it 'returns true if cvv_response_code == [A-Z], omitting D' do
      # should use cvv_response_code helper
      (%w{N P S U} << '').each do |char|
        payment.update_attribute(:cvv_response_code, char)
        expect(payment.is_cvv_risky?).to eq(true)
      end
    end

    it 'returns true for a mismatch the gateway described' do
      payment.assign_attributes(cvv_response_code: 'N', cvv_response_message: 'CVV does not match')
      expect(payment.is_cvv_risky?).to eq(true)
    end
  end

  describe '#editable?' do
    before { payment.status = state }

    context "when the state is 'checkout'" do
      let(:state) { 'checkout' }

      it { expect(payment.editable?).to eq(true) }
    end

    context "when the state is 'pending'" do
      let(:state) { 'pending' }

      it { expect(payment.editable?).to eq(true) }
    end

    %w[processing completed failed void invalid].each do |state|
      context "when the state is '#{state}'" do
        let(:state) { state }

        it { expect(payment.editable?).to eq(false) }
      end
    end
  end

  describe '#source' do
    context 'with source required enabled' do
      let(:payment) do
        Spree::Payment.create!(
          order: spree_orders(:placed),
          amount: 45.75,
          response_code: 'BGS-26',
          payment_method: payment_method,
          source: card,
          status: 'completed'
        )
      end
      let(:card) do
        Spree::CreditCard.create!(
          payment_method: spree_payment_methods(:credit_card),
          name: 'Spree Commerce',
          number: '4111111111111111',
          month: 12,
          year: 1.year.from_now.year,
          verification_value: 123,
          cc_type: 'visa'
        )
      end
      let(:payment_method) { card.payment_method }

      it { expect(payment.source).to eq(card) }

      context 'when credit card is removed' do
        before do
          card.destroy!
          payment.reload
        end

        it { expect(payment.source).to eq(card) }
        it { expect(payment.source.deleted_at).not_to be_nil }
      end
    end

    context 'with source required disabled' do
      let(:payment) do
        Spree::Payment.create!(
          order: spree_orders(:placed),
          payment_method: spree_payment_methods(:manual),
          amount: 45.75
        )
      end

      it { expect(payment.source).to be_nil }
    end
  end

  describe '#display_source_name' do
    let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 2') }
    let(:payment) do
      Spree::Payment.new(
        order: spree_orders(:placed),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-27',
        payment_method: payment_method
      )
    end

    before do
      allow(payment).to receive(:source).and_return(source)
    end

    subject { payment.display_source_name }

    context 'for source with display_name' do
      let(:source) { double('Payment Source', class: double('Payment Source Class', display_name: 'Display 554')) }

      it 'returns the display name of the source class' do
        expect(subject).to eq('Display 554')
      end
    end

    context 'for a source that names what was paid with itself' do
      let(:source) { Spree::PaymentSource.new(payment_method: spree_payment_methods(:credit_card), provider_kind: 'revolut_pay') }

      it 'returns the name the source gives' do
        expect(subject).to eq('Revolut Pay')
      end
    end

    context 'for source without display_name' do
      let(:source) { double('Payment Source', class: double('Payment Source Class', name: 'MyPaymentMethod')) }

      it 'returns the display name of the source class' do
        expect(subject).to eq('My Payment Method')
      end
    end
  end

  describe '#failure_category' do
    it 'names the category of a specific failure kind' do
      expect(Spree::Payment.new(
        order: spree_orders(:placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-28',
        failure_kind: 'insufficient_funds'
      ).failure_category).to eq('declined')
      expect(Spree::Payment.new(
        order: spree_orders(:other_placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-29',
        failure_kind: 'expired_card'
      ).failure_category).to eq('source_invalid')
    end

    it 'names a failure category as itself' do
      expect(Spree::Payment.new(
        order: spree_orders(:placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-30',
        failure_kind: 'fraud_suspected'
      ).failure_category).to eq('fraud_suspected')
    end

    it 'is nil for a payment that did not fail' do
      expect(Spree::Payment.new(
        order: spree_orders(:placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-31',
        failure_kind: nil
      ).failure_category).to be_nil
    end
  end

  describe '#reported_failure_category' do
    it 'names the category of a failed payment' do
      expect(Spree::Payment.new(
        order: spree_orders(:placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-32',
        status: 'failed',
        failure_kind: 'incorrect_cvc'
      ).reported_failure_category).to eq('incorrect_details')
    end

    it 'reads a suspected fraud as declined' do
      expect(Spree::Payment.new(
        order: spree_orders(:placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-33',
        status: 'failed',
        failure_kind: 'card_testing'
      ).reported_failure_category).to eq('declined')
    end

    it 'names a suspected fraud when asked to' do
      payment = Spree::Payment.new(
        order: spree_orders(:placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-34',
        status: 'failed',
        failure_kind: 'card_testing'
      )

      expect(payment.reported_failure_category(hide_fraud: false)).to eq('fraud_suspected')
    end

    it 'is nil for a payment that is no longer failed' do
      expect(Spree::Payment.new(
        order: spree_orders(:placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-35',
        status: 'void',
        failure_kind: 'incorrect_cvc'
      ).reported_failure_category).to be_nil
    end
  end

  describe '#gateway_dashboard_payment_url' do
    it 'returns nil when the payment method has no dashboard' do
      expect(Spree::Payment.new(
        order: spree_orders(:placed),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-4',
        payment_method: Spree::PaymentMethod::Check.create!(name: 'Check 4')
      ).gateway_dashboard_payment_url).to be_nil
    end

    let(:payment) do
      Spree::Payment.create!(
        order: spree_orders(:other_placed),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-37',
        payment_method: gateway,
        transaction_id: '123'
      )
    end

    context 'when implemented' do
      before do
        expect(gateway).to receive(:gateway_dashboard_payment_url).with(payment).and_return("https://dashboard.stripe.com/payments/#{payment.transaction_id}")
      end

      it 'returns the url' do
        expect(payment.gateway_dashboard_payment_url).to eq("https://dashboard.stripe.com/payments/#{payment.transaction_id}")
      end
    end

    context 'when the gateway returns a link that is not https' do
      it 'returns nil' do
        ['javascript:alert(1)', 'http://dashboard.example.com/payments/123', 'https://exa mple.com', 'https:javascript:alert(1)', 'https:/payments/123'].each do |url|
          allow(gateway).to receive(:gateway_dashboard_payment_url).with(payment).and_return(url)

          expect(payment.gateway_dashboard_payment_url).to be_nil
        end
      end
    end
  end

  describe '#add_gateway_processing_error' do
    subject { payment.add_gateway_processing_error('Insufficient balance on payment') }

    # A payment has no store of its own and reaches one through what it
    # settles. Resolving through `order` alone left a cart-owned payment
    # filing its error against whichever store the request named — the
    # default one in a job.
    describe 'the store its custom fields are defined in' do
      let(:other_store) { spree_stores(:other) }

      it 'is the order it settles' do
        order_payment = Spree::Payment.new(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          amount: 45.75,
          response_code: 'BGS-1',
          order: Spree::Order.create!(email: 'buyer@example.com', store: other_store)
        )

        expect(order_payment.send(:custom_field_definition_store)).to eq(other_store)
      end

      it 'is the cart it settles while checkout is still open' do
        cart_payment = Spree::Payment.new(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          amount: 45.75,
          response_code: 'BGS-1',
          order: nil,
          cart: Spree::Cart.create!(currency: 'USD', store: other_store)
        )

        expect(cart_payment.send(:custom_field_definition_store)).to eq(other_store)
      end
    end

    it 'records the error in the payment metadata' do
      payment.save!
      subject

      expect(payment.reload.metadata['gateway_processing_errors']).to eq([{ 'message' => 'Insufficient balance on payment' }])
      expect(payment.custom_fields).to be_empty
    end

    it "keeps the provider's code beside the message" do
      payment.save!
      payment.add_gateway_processing_error('Not enough balance', code: '12')

      expect(payment.reload.metadata['gateway_processing_errors']).to eq([{ 'message' => 'Not enough balance', 'code' => '12' }])
      expect(payment.gateway_processing_error_messages).to eq(['Not enough balance'])
    end

    it 'keeps a code the provider gave without a message' do
      payment.save!
      payment.add_gateway_processing_error(nil, code: '6')

      expect(payment.reload.metadata['gateway_processing_errors']).to eq([{ 'code' => '6' }])
      expect(payment.gateway_processing_error_messages).to eq([])
    end

    it 'records nothing when the provider gave neither a message nor a code' do
      payment.save!
      payment.add_gateway_processing_error('', code: nil)

      expect(payment.reload.metadata).not_to have_key('gateway_processing_errors')
    end

    it 'keeps the errors recorded before it' do
      payment.save!
      payment.add_gateway_processing_error('Gateway processing error')
      subject

      expect(payment.reload.metadata['gateway_processing_errors']).to eq(
        [{ 'message' => 'Gateway processing error' }, { 'message' => 'Insufficient balance on payment' }]
      )
    end

    it 'keeps the rest of the metadata' do
      payment.update!(metadata: { 'reference' => 'abc' })
      subject

      expect(payment.reload.metadata).to include('reference' => 'abc')
    end

    # Another process, such as a provider's webhook, wrote to the payment
    # after this copy of it was loaded.
    it 'keeps what was written to the metadata since the payment was loaded' do
      payment.save!
      described_class.where(id: payment.id).update_all(metadata: { 'provider_reference' => 'psp_1' })
      subject

      expect(payment.reload.metadata).to include(
        'provider_reference' => 'psp_1',
        'gateway_processing_errors' => [{ 'message' => 'Insufficient balance on payment' }]
      )
    end

    it 'keeps the error on a payment that is saved afterwards' do
      subject
      payment.save!

      expect(payment.reload.gateway_processing_error_messages).to eq(['Insufficient balance on payment'])
    end

    # Metadata is free-form, so an integration may have used the key first.
    it 'records and reads the error beside a value of another shape under the same key' do
      payment.update!(metadata: { 'gateway_processing_errors' => { 'code' => '51' } })
      subject

      expect(payment.reload.metadata['gateway_processing_errors']).to eq([{ 'code' => '51' }, { 'message' => 'Insufficient balance on payment' }])
      expect(payment.gateway_processing_error_messages).to eq(['Insufficient balance on payment'])
    end
  end

  describe '#has_invalid_status?' do
    let(:payment) do
      Spree::Payment.create!(
        order: spree_orders(:placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-40',
        status: status
      )
    end
    subject(:has_invalid_status?) { payment.has_invalid_status? }

    context 'when the status is invalid' do
      let(:status) { Spree::Payment::INVALID_STATUSES.first }

      it { is_expected.to be_truthy }
    end

    context 'when the status is valid' do
      let(:status) { 'completed' }

      it { is_expected.to be_falsey }

      it 'is still answered by the deprecated has_invalid_state? alias' do
        expect(Spree::Deprecation).to receive(:warn).with(/has_invalid_state\? is deprecated/)
        expect(payment.has_invalid_state?).to be_falsey
      end
    end
  end

  describe '#gateway_processing_error_messages' do
    before do
      payment.add_gateway_processing_error('Gateway processing error')
      payment.add_gateway_processing_error('Another gateway processing error')
    end

    it 'returns the gateway processing error messages' do
      expect(payment.gateway_processing_error_messages).to eq(['Gateway processing error', 'Another gateway processing error'])
    end

    # A store that has not run the 6.1 upgrade step yet.
    context 'with errors still in the pre-6.1 custom field' do
      before { payment.set_custom_field('gateway.processing_errors', [{ message: 'Card declined' }].to_json) }

      it 'reads them first, with a deprecation warning' do
        expect(Spree::Deprecation).to receive(:warn).with(/gateway.processing_errors custom field is deprecated.*Spree 6.4/)

        expect(payment.reload.gateway_processing_error_messages).to eq(
          ['Card declined', 'Gateway processing error', 'Another gateway processing error']
        )
      end
    end
  end

  describe 'events', events: true do
    describe 'completed state transition' do
      it 'publishes payment.completed event' do
        payment.started_processing!
        expect(payment).to receive(:publish_event).with('payment.completed')
        allow(payment).to receive(:publish_event).with(anything)

        payment.complete!
      end
    end

    describe 'voided state transition' do
      before do
        payment.started_processing!
        payment.pend!
      end

      it 'publishes payment.voided event' do
        expect(payment).to receive(:publish_event).with('payment.voided')
        allow(payment).to receive(:publish_event).with(anything)

        payment.void!
      end
    end
  end

  describe '#trim_remainder_to_amount_owed!' do
    let(:remainder) do
      Spree::Payment.create!(
        response_code: 'BGS-41',
        order: order,
        payment_method: gateway,
        source: card,
        status: 'pending',
        amount: 50
      )
    end

    before do
      Spree::Payment.create!(
        response_code: 'BGS-42',
        order: order,
        payment_method: gateway,
        source: card,
        status: 'completed',
        amount: 170
      )
    end

    it 'shrinks a remainder to what the order still owes' do
      expect(remainder.trim_remainder_to_amount_owed!).to be(true)
      expect(remainder.reload.amount).to eq(30)
    end

    it 'leaves a remainder another run claimed at the amount it was claimed at' do
      remainder.update_column(:status, 'processing')

      expect(remainder.trim_remainder_to_amount_owed!).to be(false)
      expect(remainder.reload.amount).to eq(50)
    end

    it 'voids a remainder when the order owes nothing' do
      order.update_columns(total: 170)

      expect(remainder.trim_remainder_to_amount_owed!).to be(false)
      expect(remainder.reload).to be_void
    end

    it 'leaves a remainder another run claimed alone when the order owes nothing' do
      order.update_columns(total: 170)
      remainder.update_column(:status, 'processing')

      expect(remainder.trim_remainder_to_amount_owed!).to be(false)
      expect(remainder.reload).to be_processing
    end
  end

  describe '#amount_owed_by_order' do
    let(:payment) do
      Spree::Payment.create!(
        response_code: 'BGS-43',
        order: order,
        payment_method: gateway,
        source: card,
        status: 'pending',
        amount: 50
      )
    end

    it 'counts a sibling waiting on its provider by what it asked to capture, once' do
      sibling = Spree::Payment.create!(
        response_code: 'BGS-44',
        order: order,
        payment_method: gateway,
        source: card,
        status: 'requested',
        amount: 100
      )
      sibling.capture_events.create!(amount: 40, status: 'requested')
      Spree::Payment.create!(
        response_code: 'BGS-45',
        order: order,
        payment_method: gateway,
        source: card,
        status: 'completed',
        amount: 20
      )

      expect(payment.amount_owed_by_order(including_in_flight: true)).to eq(140)
    end

    # A sibling's capture moves it from processing to requested, with its
    # requested capture event, in one transaction. A read that sums statuses
    # and capture events in separate statements can land between them and
    # count the sibling twice; one statement sees it once.
    it 'counts a sibling once when its capture is requested while the balance is read' do
      sibling = Spree::Payment.create!(
        response_code: 'BGS-46',
        order: order,
        payment_method: gateway,
        source: card,
        status: 'processing',
        amount: 40
      )
      Spree::Payment.create!(
        response_code: 'BGS-47',
        order: order,
        payment_method: gateway,
        source: card,
        status: 'completed',
        amount: 20
      )

      moved = false
      move_sibling = lambda do |*, payload|
        # The read of the siblings by status; the move lands right after it.
        next if moved || payload[:sql] !~ /\ASELECT .*FROM [`"]?spree_payments[`"]? WHERE .*status[`"]? IN \(/im

        moved = true
        sibling.update_column(:status, 'requested')
        sibling.capture_events.create!(amount: 40, status: 'requested')
      end

      owed = ActiveSupport::Notifications.subscribed(move_sibling, 'sql.active_record') do
        payment.amount_owed_by_order(including_in_flight: true)
      end

      expect(moved).to be(true)
      expect(owed).to eq(140)
    end

    it 'leaves order payment processing charging a payment still owed when a sibling capture is requested meanwhile' do
      # Its own order, without the payment the outer setup adds.
      other_order = spree_orders(:other_empty).tap { |order| order.update!(total: 80) }
      sibling = Spree::Payment.create!(
        response_code: 'BGS-48',
        order: other_order,
        payment_method: gateway,
        source: card,
        status: 'processing',
        amount: 40
      )
      needed = Spree::Payment.create!(
        response_code: 'BGS-49',
        order: other_order,
        payment_method: gateway,
        source: card,
        status: 'checkout',
        amount: 40
      )
      processed = []
      allow(Spree.payment_process_workflow).to receive(:call) do |payment:, **|
        processed << payment
        Spree::ServiceModule::Result.new(true, payment, nil)
      end

      moved = false
      move_sibling = lambda do |*, payload|
        next if moved || payload[:sql] !~ /\ASELECT .*FROM [`"]?spree_payments[`"]? WHERE .*status[`"]? IN \(/im

        moved = true
        sibling.update_column(:status, 'requested')
        sibling.capture_events.create!(amount: 40, status: 'requested')
      end

      ActiveSupport::Notifications.subscribed(move_sibling, 'sql.active_record') { other_order.process_payments! }

      expect(moved).to be(true)
      expect(processed).to eq([needed])
    end
  end
end
