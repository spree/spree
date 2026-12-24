require 'spec_helper'

RSpec.describe Spree::PaymentSource, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:payment_method) { Spree::Gateway::CustomPaymentSourceMethod.create!(name: 'Custom 1') }
  let(:payment_source) { Spree::PaymentSource.create!(customer: user, payment_method: payment_method) }
  let(:user) { spree_customers(:jane) }

  describe 'validations' do
    let(:other_payment_method) { Spree::Gateway::CustomPaymentSourceMethod.create!(name: 'Custom 2') }

    before { Spree::PaymentSource.create!(payment_method: payment_method, gateway_payment_profile_id: 'profile-1') }

    it 'rejects a duplicate gateway payment profile under the same payment method' do
      duplicate = Spree::PaymentSource.new(payment_method: payment_method, gateway_payment_profile_id: 'profile-1')

      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:gateway_payment_profile_id]).to include('has already been taken')
    end

    it 'allows the same gateway payment profile under a different payment method' do
      other = Spree::PaymentSource.new(payment_method: other_payment_method, gateway_payment_profile_id: 'profile-1')

      expect(other).to be_valid
    end
  end

  describe 'what the customer paid with' do
    it 'is named by the family when the source has no kind of its own' do
      expect(payment_source).to have_attributes(api_type: 'payment_source', display_name: 'Payment Source')
    end

    it "is named by its class, never the class's full name" do
      payment_source.update_column(:type, 'SpreeStripe::PaymentSources::AfterPay')

      expect(payment_source.api_type).to eq('after_pay')
    end

    it "is named as the payment provider names it when the provider's kind has no class" do
      payment_source.update!(provider_kind: 'mb_way')

      expect(payment_source.reload).to have_attributes(api_type: 'mb_way', display_name: 'Mb Way', metadata: { 'provider_kind' => 'mb_way' })
    end
  end

  describe '#gateway_customer' do
    let!(:gateway_customer) do
      Spree::GatewayCustomer.create!(
        profile_id: 'cus_1',
        payment_method: payment_method,
        customer: user
      )
    end

    context 'when user is present' do
      it 'returns the gateway customer for the user' do
        expect(payment_source.gateway_customer).to eq(gateway_customer)
      end
    end

    context 'when user is not present' do
      let(:payment_source) { Spree::PaymentSource.create!(customer: nil, payment_method: payment_method) }

      it 'returns nil' do
        expect(payment_source.gateway_customer).to be_nil
      end
    end
  end

  describe '#remove_from_customer!' do
    let(:cart) { spree_orders(:unpacked) }
    let!(:cart_payment) do
      Spree::Payment.create!(
        response_code: 'BGS-1',
        order: cart,
        source: payment_source,
        payment_method: payment_method,
        status: 'checkout',
        amount: 0
      )
    end
    let!(:placed_payment) do
      Spree::Payment.create!(
        amount: 45.75,
        response_code: 'BGS-2',
        order: spree_orders(:placed),
        source: payment_source,
        payment_method: payment_method,
        status: 'completed'
      )
    end

    it 'leaves the source on placed payments and invalidates those of an unplaced order' do
      payment_source.remove_from_customer!

      expect(payment_source.reload.customer).to be_nil
      expect(placed_payment.reload).to have_attributes(source: payment_source, status: 'completed')
      expect(cart_payment.reload.status).to eq('invalid')
    end

    it 'asks its payment method to remove it at the provider' do
      payment_source.update!(gateway_payment_profile_id: 'SRC1')

      expect { payment_source.remove_from_customer! }.
        to have_enqueued_job(Spree::Payments::RemoveSavedCardJob).with(payment_source.id, 'Spree::PaymentSource')
    end
  end
end
