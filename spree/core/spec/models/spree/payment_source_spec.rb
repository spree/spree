require 'spec_helper'

RSpec.describe Spree::PaymentSource, type: :model do
  let(:store) { @default_store }
  let(:payment_method) { create(:custom_payment_method) }
  let(:payment_source) { create(:payment_source, customer: user, payment_method: payment_method) }
  let(:user) { create(:user) }

  describe 'validations' do
    let(:other_payment_method) { create(:custom_payment_method) }

    before { create(:payment_source, payment_method: payment_method, gateway_payment_profile_id: 'profile-1') }

    it 'rejects a duplicate gateway payment profile under the same payment method' do
      duplicate = build(:payment_source, payment_method: payment_method, gateway_payment_profile_id: 'profile-1')

      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:gateway_payment_profile_id]).to include('has already been taken')
    end

    it 'allows the same gateway payment profile under a different payment method' do
      other = build(:payment_source, payment_method: other_payment_method, gateway_payment_profile_id: 'profile-1')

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
    let!(:gateway_customer) { create(:gateway_customer, payment_method: payment_method, customer: user) }

    context 'when user is present' do
      it 'returns the gateway customer for the user' do
        expect(payment_source.gateway_customer).to eq(gateway_customer)
      end
    end

    context 'when user is not present' do
      let(:payment_source) { create(:payment_source, customer: nil, payment_method: payment_method) }

      it 'returns nil' do
        expect(payment_source.gateway_customer).to be_nil
      end
    end
  end

  describe '#remove_from_customer!' do
    let(:cart) { create(:order_with_totals, store: store) }
    let!(:cart_payment) { create(:payment, order: cart, source: payment_source, payment_method: payment_method, status: 'checkout', amount: 0) }
    let!(:placed_payment) do
      create(:payment, order: create(:completed_order_with_totals, store: store), source: payment_source,
                       payment_method: payment_method, status: 'completed')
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
