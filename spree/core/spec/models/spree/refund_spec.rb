require 'spec_helper'

describe Spree::Refund, type: :model do
  use_record_fixtures

  describe 'shared examples' do
    before do
      allow_any_instance_of(Spree::Refund).to receive(:amount_is_less_than_or_equal_to_allowed_amount)
    end

    let(:new_record) do
      Spree::Refund.new(
        payment: spree_payments(:ready_to_ship), amount: 10, status: 'completed', transaction_id: 'refund-1',
        reason: Spree::RefundReason.create!(name: 'Goodwill')
      )
    end

    it_behaves_like 'metadata'
    it_behaves_like 'lifecycle events'
  end

  describe 'status' do
    let(:payment) do
      Spree::Payment.create!(
        order: spree_orders(:placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-1',
        status: 'completed',
        amount: 100
      )
    end
    let!(:completed) do
      Spree::Refund.create!(
        transaction_id: 'refund-1',
        reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
        status: 'completed',
        payment: payment,
        amount: 10
      )
    end
    let!(:unset) do
      Spree::Refund.create!(
        transaction_id: 'refund-2',
        reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
        status: 'completed',
        payment: payment,
        amount: 10
      ).tap { |refund| refund.update_column(:status, nil) }
    end
    let!(:requested) do
      Spree::Refund.create!(
        transaction_id: 'refund-3',
        reason: Spree::RefundReason.create!(name: 'Goodwill 3'),
        status: 'requested',
        payment: payment,
        amount: 10
      )
    end
    let!(:failed) do
      Spree::Refund.create!(
        transaction_id: 'refund-4',
        reason: Spree::RefundReason.create!(name: 'Goodwill 4'),
        status: 'failed',
        failure_reason: 'Refused by the provider',
        payment: payment,
        amount: 10
      )
    end

    it 'reads an empty status as completed' do
      expect(unset.reload.status).to eq('completed')
      expect(unset).to be_completed
    end

    it 'returns completed and empty rows from completed_or_unset' do
      expect(described_class.completed_or_unset).to contain_exactly(completed, unset)
    end

    it 'returns every row that has not failed from not_failed' do
      expect(described_class.not_failed).to contain_exactly(completed, unset, requested)
    end
  end

  describe '#amount=' do
    let(:refund) do
      Spree::Refund.new(
        payment: Spree::Payment.create!(order: spree_orders(:placed), payment_method: spree_payment_methods(:credit_card),
                                        source: spree_credit_cards(:ready_to_ship), amount: 45.75, response_code: 'BGS-2'),
        amount: 100,
        transaction_id: 'refund-5',
        reason: Spree::RefundReason.create!(name: 'Goodwill 5'),
        status: 'completed'
      )
    end

    it 'stores a canonical decimal exactly under a comma-decimal locale' do
      I18n.with_locale(:nl) { refund.amount = '49.50' }
      expect(refund.amount).to eq(BigDecimal('49.50'))
    end

    # The column keeps four decimals; a refund keeps its currency's two.
    it 'refuses a fraction of a cent' do
      refund.amount = '10.0049'

      expect(refund).not_to be_valid
      expect(refund.errors.details[:amount]).to include(error: :too_many_decimals, count: 2)
    end
  end

  describe '#perform!' do
    subject { refund.perform! }

    let(:refund) do
      Spree::Refund.create!(
        status: 'completed',
        payment: payment,
        amount: amount,
        reason: refund_reason,
        transaction_id: nil
      )
    end

    let(:amount) { 50.0 }
    let(:gateway_amount) { Spree::Money.new(BigDecimal(amount.to_s), currency: payment.currency) }

    let(:authorization) { 'fake-refund-transaction-1' }

    let(:payment) do
      Spree::Payment.create!(
        order: spree_orders(:placed),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-3',
        amount: payment_amount,
        payment_method: payment_method
      )
    end
    let(:payment_amount) { amount * 2 }
    let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1') }

    let(:refund_reason) { Spree::RefundReason.create!(name: 'Refund for return 1') }

    let(:gateway_response) do
      Spree::PaymentResponse.new(
        gateway_response_success,
        gateway_response_message,
        gateway_response_params,
        gateway_response_options
      )
    end
    let(:gateway_response_success) { true }
    let(:gateway_response_message) { '' }
    let(:gateway_response_params) { {} }
    let(:gateway_response_options) { { authorization: authorization } }

    before do
      allow(payment.payment_method).
        to receive(:credit).
        with(gateway_amount, payment.source, payment.transaction_id, originator: an_instance_of(Spree::Refund)).
        and_return(gateway_response)
    end

    context 'with an amount a float cannot hold exactly' do
      let(:amount) { BigDecimal('1.15') }

      it 'credits the exact amount at the gateway' do
        subject

        expect(payment.payment_method).to have_received(:credit).with(Spree::Money.new(BigDecimal('1.15'), currency: 'USD'), any_args)
      end
    end

    it 'is never attempted by creation alone' do
      expect(payment.payment_method).not_to receive(:credit)

      refund
    end

    context 'when the refund was already credited' do
      let(:refund) do
        Spree::Refund.create!(
          status: 'completed',
          payment: payment,
          amount: amount,
          reason: refund_reason,
          transaction_id: '12kfjas0'
        )
      end

      it 'does not attempt to process a transaction' do
        expect(payment.payment_method).not_to receive(:credit)

        subject
      end

      it 'maintains the transaction id' do
        subject
        expect(refund.reload.transaction_id).to eq '12kfjas0'
      end
    end

    context 'processing is successful' do
      # Creation no longer credits, so the count and return-value examples moved
      # to the workflow spec; the instrumentation belongs with the call itself.
      it 'instruments the credit gateway call as gateway.spree_payments' do
        notifications = []
        subscriber = ActiveSupport::Notifications.subscribe('gateway.spree_payments') do |*, payload|
          notifications << payload
        end

        subject

        expect(notifications.sole).to include(action: 'credit', payment_method_type: payment_method.type)
      ensure
        ActiveSupport::Notifications.unsubscribe(subscriber)
      end

      it 'saves the returned authorization value' do
        subject
        expect(refund.reload.transaction_id).to eq authorization
      end

      it 'attempts to process a transaction' do
        expect(payment.payment_method).to receive(:credit).once

        subject
      end

      it 'recalculates order totals' do
        refund
        expect { subject }.to change { payment.order.reload.updated_at }
      end
    end

    context 'processing fails' do
      let(:gateway_response_success) { false }
      let(:gateway_response_message) { 'failure message' }

      it 'raises and leaves the refund uncredited for the caller to handle' do
        expect { subject }.to raise_error(Spree::Core::GatewayError, gateway_response_message)

        expect(refund.reload.transaction_id).to be_nil
      end
    end

    context 'without payment profiles supported' do
      before do
        allow(payment.payment_method).to receive(:payment_profiles_supported?).and_return(false)
      end

      it 'does not supply the payment source' do
        expect(payment.payment_method).
          to receive(:credit).
          with(gateway_amount, payment.transaction_id, originator: an_instance_of(Spree::Refund)).
          and_return(gateway_response)

        subject
      end
    end

    context 'with payment profiles supported' do
      before do
        allow(payment.payment_method).to receive(:payment_profiles_supported?).and_return(true)
      end

      it 'supplies the payment source' do
        expect(payment.payment_method).
          to receive(:credit).
          with(gateway_amount, payment.source, payment.transaction_id, originator: an_instance_of(Spree::Refund)).
          and_return(gateway_response)

        subject
      end
    end

    context 'with a gateway connection error' do
      before do
        expect(payment.payment_method).to receive(:credit).with(
          gateway_amount,
          payment.source,
          payment.transaction_id,
          originator: an_instance_of(Spree::Refund)
        ).and_raise(Spree::PaymentConnectionError.new('gateway_error'))
      end

      it 'raises Spree::Core::GatewayError' do
        expect { subject }.to raise_error(Spree::Core::GatewayError, I18n.t('spree.unable_to_connect_to_gateway'))
      end
    end

    context 'with amount too large' do
      let(:payment_amount) { 10 }
      let(:amount) { payment_amount * 2 }

      it 'refuses to create the refund' do
        expect { refund }.to raise_error { |error|
          expect(error).to be_a(ActiveRecord::RecordInvalid)
          expect(error.record.errors.full_messages).to eq ["Amount #{I18n.t('activerecord.errors.models.spree/refund.attributes.amount.greater_than_allowed')}"]
        }
      end
    end
  end

  describe '#return_line_items' do
    subject { refund.return_line_items }

    let(:refund) do
      Spree::Refund.create!(
        payment: Spree::Payment.create!(order: spree_orders(:placed), payment_method: spree_payment_methods(:credit_card),
                                        source: spree_credit_cards(:ready_to_ship), amount: 45.75, response_code: 'BGS-4'),
        transaction_id: 'refund-8',
        reason: Spree::RefundReason.create!(name: 'Goodwill 8'),
        status: 'completed',
        amount: 10,
        originator: originator
      )
    end

    context 'when the refund came from a return' do
      let(:originator) do
        fulfillment_item = spree_fulfillment_items(:shipped)

        Spree::Return.create!(
          order: spree_orders(:shipped),
          store: @default_store,
          stock_location: spree_stock_locations(:warehouse),
          status: 'received',
          received_at: Time.current,
          return_line_items: [
            Spree::ReturnLineItem.new(
              fulfillment_item: fulfillment_item,
              line_item: fulfillment_item.line_item,
              variant: fulfillment_item.variant,
              quantity: 1,
              received_quantity: 1
            )
          ]
        )
      end

      it { is_expected.to match_array(originator.return_line_items) }
    end

    context 'when the refund was issued manually' do
      let(:originator) { nil }

      it { is_expected.to eq([]) }
    end
  end
end
