require 'spec_helper'

describe 'Payment' do
  use_record_fixtures

  context '#cancel!' do
    subject { payment.cancel! }

    let(:store) { @default_store }

    context 'a store credit' do
      let(:store_credit) do
        Spree::StoreCredit.create!(
          customer: spree_customers(:jane),
          amount: 150,
          currency: 'USD',
          created_by: spree_admin_users(:admin),
          amount_used: captured_amount,
          store: store
        )
      end
      let(:auth_code) { '1-SC-20141111111111' }
      let(:captured_amount) { 10.0 }
      let(:order) { spree_orders(:empty).tap { |order| order.update!(customer: spree_customers(:jane), total: 100) } }
      let(:payment) do
        Spree::Payment.create!(
          order: order,
          payment_method: Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit', auto_capture: true, store: store),
          source: store_credit,
          amount: 45.75,
          response_code: auth_code
        )
      end

      let!(:capture_event) do
        Spree::StoreCreditEvent.create!(
          action: Spree::StoreCredit::CAPTURE_ACTION,
          authorization_code: auth_code,
          amount: captured_amount,
          store_credit: store_credit
        )
      end

      let(:successful_response) do
        Spree::PaymentResponse.new(
          true,
          I18n.t('spree.store_credit_payment_method.successful_action', action: :cancel),
          {},
          authorization: payment.response_code
        )
      end

      let(:failed_response) do
        Spree::PaymentResponse.new(
          false,
          I18n.t('spree.store_credit_payment_method.unable_to_find_for_action', action: :cancel,
                                                                           auth_code: payment.response_code),
          {},
          {}
        )
      end

      it 'attempts to cancels the payment' do
        expect(payment.payment_method).to receive(:cancel).with(payment.response_code, payment, refund: true) { successful_response }
        subject
      end

      context 'cancels successfully' do
        it 'voids the payment', retry: 3 do
          expect { subject }.to change(payment, :status).to('void')
        end
      end

      context 'does not cancel successfully' do
        it 'does not change the payment state' do
          expect(payment.payment_method).to receive(:cancel).with(payment.response_code, payment, refund: true) { failed_response }
          expect { subject }.to raise_error(Spree::Core::GatewayError)
          expect(payment.reload.status).not_to eq 'void'
        end
      end
    end
  end
end
