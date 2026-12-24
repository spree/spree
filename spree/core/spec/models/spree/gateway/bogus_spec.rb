require 'spec_helper'

module Spree
  describe Gateway::Bogus, type: :model do
    use_record_fixtures

    let(:bogus) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1') }
    let!(:cc) do
      Spree::CreditCard.create!(
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa',
        payment_method: bogus,
        gateway_customer_profile_id: 'BGS-RERTERT'
      )
    end

    it 'disable recurring contract by destroying payment source' do
      bogus.disable_customer_profile(cc)
      expect(cc.gateway_customer_profile_id).to be_nil
    end

    it 'refuses to capture a payment marked as awaiting authorization' do
      expect(bogus.can_capture?(Spree::Payment.new(
                                  order: spree_orders(:placed),
                                  payment_method: spree_payment_methods(:credit_card),
                                  source: spree_credit_cards(:ready_to_ship),
                                  amount: 45.75,
                                  response_code: 'BGS-1',
                                  metadata: { 'bogus_awaiting_authorization' => true }
                                ))).to be(false)
      expect(bogus.can_capture?(Spree::Payment.new(
                                  order: spree_orders(:other_placed),
                                  payment_method: spree_payment_methods(:credit_card),
                                  source: spree_credit_cards(:ready_to_ship),
                                  amount: 45.75,
                                  response_code: 'BGS-2'
                                ))).to be(true)
    end

    it 'can charge a saved source with no buyer present' do
      expect(bogus.unattended_payments_supported?).to be(true)
    end

    describe '#create_payment_session' do
      let(:order) { spree_orders(:draft) }

      it 'records a request to save the source for unattended payments' do
        session = bogus.create_payment_session(order: order, save_for_unattended_payments: true)

        expect(session.external_data['save_for_unattended_payments']).to be(true)
        expect(bogus.create_payment_session(order: order).external_data).not_to have_key('save_for_unattended_payments')
      end

      it 'refuses to save a source for a guest' do
        order.update_columns(customer_id: nil)

        expect { bogus.create_payment_session(order: order, save_for_unattended_payments: true) }.
          to raise_error(Spree::Core::GatewayError)
      end
    end

    describe 'failure kinds' do
      Spree::Gateway::Bogus::FAILURE_KIND_CARDS.each do |kind, number|
        it "fails a card numbered #{number} as #{kind}" do
          response = bogus.purchase(1000, Spree::CreditCard.new(
                                            payment_method: spree_payment_methods(:credit_card),
                                            name: 'Spree Commerce',
                                            month: 12,
                                            year: 1.year.from_now.year,
                                            verification_value: 123,
                                            cc_type: 'visa',
                                            number: number
                                          ), {})

          expect(response).not_to be_success
          expect(response.failure_kind).to eq(kind)
        end

        it "fails a saved card whose profile is #{number} as #{kind}, even with a valid customer profile" do
          card = Spree::CreditCard.create!(
            name: 'Spree Commerce',
            number: '4111111111111111',
            month: 12,
            year: 1.year.from_now.year,
            verification_value: 123,
            cc_type: 'visa',
            payment_method: bogus,
            gateway_customer_profile_id: 'BGS-123',
            gateway_payment_profile_id: number
          )
          card = Spree::CreditCard.find(card.id)

          expect(bogus.authorize(1000, card, {}).failure_kind).to eq(kind)
        end
      end
    end

    describe 'requested mode' do
      it 'answers at once with the preference off' do
        expect(bogus.capture(1000, 'BGS-123', {})).not_to be_requested
        expect(bogus.void('BGS-123', cc, {})).not_to be_requested
        expect(bogus.credit(1000, cc, 'BGS-123', {})).not_to be_requested
      end

      context 'with the preference on' do
        before { bogus.preferred_requested_mode = true }

        it 'answers a capture as requested, with a reference' do
          response = bogus.capture(1000, 'BGS-123', {})

          expect(response).to be_success
          expect(response).to be_requested
          expect(response.reference).to start_with('BGS-capture-')
        end

        it 'answers a void as requested' do
          expect(bogus.void('BGS-123', cc, {})).to be_requested
        end

        it 'answers the cancel of an uncaptured payment as requested, and of a captured one at once' do
          expect(bogus.cancel('BGS-123', Spree::Payment.new(
                                           order: spree_orders(:placed),
                                           payment_method: spree_payment_methods(:credit_card),
                                           source: spree_credit_cards(:ready_to_ship),
                                           amount: 45.75,
                                           response_code: 'BGS-3',
                                           status: 'pending'
                                         ))).to be_requested
          expect(bogus.cancel('BGS-123', Spree::Payment.new(
                                           order: spree_orders(:other_placed),
                                           payment_method: spree_payment_methods(:credit_card),
                                           source: spree_credit_cards(:ready_to_ship),
                                           amount: 45.75,
                                           response_code: 'BGS-4',
                                           status: 'completed'
                                         ))).not_to be_requested
        end

        it 'answers a refund as requested, with its reference as the authorization' do
          response = bogus.credit(1000, cc, 'BGS-123', {})

          expect(response).to be_requested
          expect(response.authorization).to start_with('BGS-refund-')
        end
      end
    end

    describe '#parse_webhook_event' do
      let!(:payment) do
        Spree::Payment.create!(
          order: spree_orders(:placed),
          source: spree_credit_cards(:ready_to_ship),
          amount: 45.75,
          payment_method: bogus,
          status: 'requested',
          response_code: 'BGS-PAY'
        )
      end

      it 'is not implemented with requested mode off' do
        expect { bogus.parse_webhook_event('{}', {}) }.to raise_error(NotImplementedError)
      end

      context 'in requested mode' do
        before { bogus.update!(preferred_requested_mode: true) }

        def parse(body)
          bogus.parse_webhook_event(body.to_json, {})
        end

        it 'names the record by its reference, without looking it up' do
          expect(parse(action: 'capture_failed', reference: 'BGS-capture-1', reason: 'Expired')).
            to eq(action: :capture_failed, reference: 'BGS-capture-1', metadata: { 'reason' => 'Expired' })
        end

        it 'does not act on an unknown action or a missing reference' do
          expect(parse(action: 'captured', reference: 'BGS-capture-1')).to be_nil
          expect(parse(action: 'refund_succeeded')).to be_nil
        end

        it 'refuses a body that is not JSON' do
          expect { bogus.parse_webhook_event('not json', {}) }.to raise_error(Spree::PaymentMethod::WebhookSignatureError)
        end
      end
    end

    # PaymentMethod's default, which Bogus keeps.
    describe '#modification_record' do
      let!(:payment) do
        Spree::Payment.create!(
          order: spree_orders(:placed),
          source: spree_credit_cards(:ready_to_ship),
          amount: 45.75,
          payment_method: bogus,
          status: 'requested',
          response_code: 'BGS-PAY'
        )
      end

      it 'finds the capture event by its transaction id' do
        event = payment.capture_events.create!(amount: 10, status: 'requested', transaction_id: 'BGS-capture-1')

        expect(bogus.modification_record(:capture_failed, 'BGS-capture-1')).to eq(event)
      end

      it 'finds a payment waiting on its void, or already void, by its response code' do
        expect(bogus.modification_record(:void_succeeded, 'BGS-PAY')).to eq(payment)

        payment.update_columns(status: 'void')
        expect(bogus.modification_record(:void_succeeded, 'BGS-PAY')).to eq(payment)

        payment.update_columns(status: 'pending')
        expect(bogus.modification_record(:void_succeeded, 'BGS-PAY')).to be_nil
      end

      it 'finds the refund by its transaction id' do
        refund = Spree::Refund.create!(
          reason: Spree::RefundReason.create!(name: 'Goodwill 7'),
          status: 'requested',
          amount: 10,
          payment: Spree::Payment.create!(order: spree_orders(:other_placed), source: spree_credit_cards(:ready_to_ship), amount: 45.75,
                                          response_code: 'BGS-7', payment_method: bogus, status: 'completed'),
          transaction_id: 'BGS-refund-1'
        )

        expect(bogus.modification_record(:refund_succeeded, 'BGS-refund-1')).to eq(refund)
      end

      it "answers nil for a record not written yet, or another method's" do
        Spree::Payment.create!(
          order: spree_orders(:other_placed),
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          amount: 45.75,
          status: 'requested',
          response_code: 'BGS-OTHER'
        )

        expect(bogus.modification_record(:capture_succeeded, 'BGS-capture-2')).to be_nil
        expect(bogus.modification_record(:void_succeeded, 'BGS-OTHER')).to be_nil
      end
    end

    describe '#gateway_dashboard_payment_url' do
      it 'links to the payment by its transaction id' do
        expect(bogus.gateway_dashboard_payment_url(Spree::Payment.new(
                                                     order: spree_orders(:placed),
                                                     payment_method: spree_payment_methods(:credit_card),
                                                     source: spree_credit_cards(:ready_to_ship),
                                                     amount: 45.75,
                                                     response_code: 'BGS-123'
                                                   ))).to eq('https://dashboard.bogus.example/payments/BGS-123')
      end

      it 'returns nil before the payment is charged' do
        expect(bogus.gateway_dashboard_payment_url(Spree::Payment.new(
                                                     order: spree_orders(:placed),
                                                     payment_method: spree_payment_methods(:credit_card),
                                                     source: spree_credit_cards(:ready_to_ship),
                                                     amount: 45.75,
                                                     response_code: nil
                                                   ))).to be_nil
      end
    end
  end
end
