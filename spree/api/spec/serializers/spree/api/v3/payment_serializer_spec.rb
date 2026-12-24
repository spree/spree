require 'spec_helper'

RSpec.describe Spree::Api::V3::PaymentSerializer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:base_params) { { store: store, currency: store.default_currency } }

  subject { described_class.new(payment, params: base_params).to_h }

  describe 'failure_category' do
    let(:payment) do
      Spree::Payment.create!(
        order: spree_orders(:placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-1'
      )
    end

    it 'tells the customer the category of a failure reason' do
      payment.update_columns(status: 'failed', failure_kind: 'incorrect_cvc')

      expect(subject['failure_category']).to eq('incorrect_details')
    end

    it 'reads a suspected fraud as declined' do
      payment.update_columns(status: 'failed', failure_kind: 'card_testing')

      expect(subject['failure_category']).to eq('declined')
    end

    it 'names a suspected fraud in a webhook payload' do
      payment.update_columns(status: 'failed', failure_kind: 'card_testing')

      expect(payment.reload.event_payload['failure_category']).to eq('fraud_suspected')
    end

    it 'is null when no reason was recorded' do
      expect(subject['failure_category']).to be_nil
    end

    it 'is null for a payment that is no longer failed' do
      payment.update_columns(status: 'void', failure_kind: 'incorrect_cvc')

      expect(subject['failure_category']).to be_nil
    end
  end

  describe 'serialized attributes' do
    let(:payment) do
      Spree::Payment.create!(
        order: spree_orders(:placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-2'
      )
    end

    it 'includes standard attributes' do
      expect(subject).to include(
        'id' => payment.prefixed_id,
        'status' => 'checkout',
        'number' => payment.number,
        'response_code' => payment.response_code
      )
      expect(subject['amount']).to be_present
    end

    it 'includes prefixed payment_method_id' do
      expect(subject['payment_method_id']).to eq(payment.payment_method.prefixed_id)
    end

    it 'includes display_amount' do
      expect(subject['display_amount']).to be_present
    end

    it 'does not include timestamps in Store API' do
      expect(subject).not_to have_key('created_at')
      expect(subject).not_to have_key('updated_at')
    end

    it "passes nested expands to the payment's source" do
      definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_1',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::CreditCard'
      )
      Spree::CustomField.create!(
        type: 'Spree::CustomFields::ShortText',
        resource: payment.source,
        custom_field_definition: definition,
        value: 'public'
      )

      result = described_class.new(payment, params: base_params.merge(expand: ['source.custom_fields'])).to_h

      expect(result['source']['custom_fields'].pluck('value')).to eq(['public'])
    end

    it 'includes payment_method association' do
      expect(subject['payment_method']).to be_a(Hash)
      expect(subject['payment_method']['id']).to eq(payment.payment_method.prefixed_id)
    end
  end

  describe 'source serialization' do
    context 'with credit card source' do
      let(:payment) do
        Spree::Payment.create!(
          order: spree_orders(:placed),
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          amount: 45.75,
          response_code: 'BGS-3'
        )
      end

      it 'returns credit_card as source_type' do
        expect(subject['source_type']).to eq('credit_card')
      end

      it 'returns prefixed source_id' do
        expect(subject['source_id']).to eq(payment.source.prefixed_id)
      end

      it 'serializes the credit card source' do
        expect(subject['source']).to be_a(Hash)
        expect(subject['source']['id']).to eq(payment.source.prefixed_id)
        expect(subject['source']).to have_key('brand')
        expect(subject['source']).to have_key('last4')
        expect(subject['source']).to have_key('month')
        expect(subject['source']).to have_key('year')
        expect(subject['source']).to have_key('name')
      end
    end

    context 'with payment source (non-credit card)' do
      let(:payment) do
        payment_method = Spree::Gateway::CustomPaymentSourceMethod.create!(name: 'Custom')
        order = spree_orders(:placed)
        source = Spree::PaymentSource.create!(payment_method: payment_method, customer: order.customer, gateway_payment_profile_id: 'src_1')
        Spree::Payment.create!(order: order, payment_method: payment_method, source: source, amount: 45.75)
      end

      it 'returns payment_source as source_type' do
        expect(subject['source_type']).to eq('payment_source')
      end

      it 'returns prefixed source_id' do
        expect(subject['source_id']).to eq(payment.source.prefixed_id)
      end

      it 'serializes the payment source' do
        expect(subject['source']).to be_a(Hash)
        expect(subject['source']['id']).to eq(payment.source.prefixed_id)
        expect(subject['source']).to have_key('gateway_payment_profile_id')
      end
    end

    context 'with store credit source' do
      let(:payment) do
        order = spree_orders(:placed).tap { |placed| placed.update!(customer: spree_customers(:sam)) }
        store_credit = Spree::StoreCredit.create!(
          store: store, customer: order.customer, amount: 150, currency: 'USD', created_by: spree_admin_users(:admin)
        )
        Spree::Payment.create!(
          order: order, payment_method: Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit'), source: store_credit, amount: 45.75
        )
      end

      it 'returns store_credit as source_type' do
        expect(subject['source_type']).to eq('store_credit')
      end

      it 'returns prefixed source_id' do
        expect(subject['source_id']).to eq(payment.source.prefixed_id)
      end

      it 'serializes the store credit source' do
        expect(subject['source']).to be_a(Hash)
        expect(subject['source']['id']).to eq(payment.source.prefixed_id)
        expect(subject['source']).to have_key('amount_remaining')
        expect(subject['source']).to have_key('display_amount_remaining')
        expect(subject['source']).to have_key('currency')
      end
    end

    context 'without source (e.g. check payment)' do
      let(:payment) do
        Spree::Payment.create!(
          order: spree_orders(:placed),
          payment_method: spree_payment_methods(:manual),
          amount: 45.75
        )
      end

      it 'returns nil for source_type' do
        expect(subject['source_type']).to be_nil
      end

      it 'returns nil for source_id' do
        expect(subject['source_id']).to be_nil
      end

      it 'returns nil for source' do
        expect(subject['source']).to be_nil
      end
    end
  end
end
