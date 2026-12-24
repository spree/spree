require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Customers::CreditCardsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:customer) { spree_customers(:jane) }
  let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1') }
  let!(:credit_card) do
    Spree::CreditCard.create!(
      name: 'Spree Commerce',
      number: '4111111111111111',
      month: 12,
      year: 1.year.from_now.year,
      verification_value: 123,
      cc_type: 'visa',
      customer: customer,
      payment_method: payment_method
    )
  end

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'expands the payment method for a caller who can read it' do
      get :index, params: { customer_id: customer.prefixed_id, expand: 'payment_method' }, as: :json

      expect(json_response['data'].first['payment_method']).to include('id' => payment_method.prefixed_id)
    end

    # The payment method is settings; a key for customers alone reads the card
    # and its payment_method_id, not the method's record.
    context 'with a key that reads customers only' do
      let(:customers_key) do
        Spree::ApiKey.create!(
          name: 'API key 1',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: ['read_customers']
        )
      end
      let(:headers) { { 'x-spree-api-key' => customers_key.plaintext_token } }

      it 'drops the payment method expansion' do
        get :index, params: { customer_id: customer.prefixed_id, expand: 'payment_method' }, as: :json

        expect(response).to have_http_status(:ok)
        card = json_response['data'].first
        expect(card['payment_method_id']).to eq(payment_method.prefixed_id)
        expect(card).not_to have_key('payment_method')
      end
    end

    context 'with a key that reads customers and payments' do
      let(:payments_key) do
        Spree::ApiKey.create!(
          name: 'API key 2',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: %w[read_customers read_payments]
        )
      end
      let(:headers) { { 'x-spree-api-key' => payments_key.plaintext_token } }

      it 'expands the payment method' do
        get :index, params: { customer_id: customer.prefixed_id, expand: 'payment_method' }, as: :json

        expect(json_response['data'].first['payment_method']).to include('id' => payment_method.prefixed_id)
      end
    end

    it 'returns the customer credit cards' do
      get :index, params: { customer_id: customer.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data']).to be_an(Array)
      expect(json_response['data'].map { |c| c['id'] }).to include(credit_card.prefixed_id)
    end

    it 'lists only cards saved through the given payment method' do
      other_method = Spree::Gateway::Bogus.create!(name: 'Credit Card 2')
      other_card = Spree::CreditCard.create!(
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa',
        customer: customer,
        payment_method: other_method
      )

      get :index, params: {
        customer_id: customer.prefixed_id,
        q: { payment_method_id_eq: payment_method.prefixed_id }
      }, as: :json

      ids = json_response['data'].pluck('id')
      expect(ids).to include(credit_card.prefixed_id)
      expect(ids).not_to include(other_card.prefixed_id)
    end

    context 'when customer has no cards' do
      let(:customer) { spree_customers(:sam) }
      let!(:credit_card) { nil }

      it 'returns an empty array' do
        get :index, params: { customer_id: customer.prefixed_id }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data']).to eq([])
      end
    end

    context 'when customer does not exist' do
      it 'returns 404' do
        get :index, params: { customer_id: 'cus_unknown' }, as: :json

        expect(response).to have_http_status(:not_found)
      end
    end

    # Broken object-level authorization: the nested index must enforce the
    # caller's ability on the parent customer. A customer the caller can't view
    # is filtered out of the ability-scoped lookup, so it 404s rather than
    # leaking its existence as a 403.
    context 'with a limited-role admin that cannot read customers' do
      include_context 'API v3 Admin with custom permissions'

      let(:custom_permissions) { %w[read_products] }

      it 'cannot read another customer\'s credit cards' do
        get :index, params: { customer_id: customer.prefixed_id }, as: :json

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'GET #show' do
    it 'returns the credit card' do
      get :show, params: { customer_id: customer.prefixed_id, id: credit_card.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(credit_card.prefixed_id)
    end

    context 'when card belongs to a different customer (security check)' do
      let(:other_customer) { spree_customers(:sam) }
      let!(:other_card) do
        Spree::CreditCard.create!(
          name: 'Spree Commerce',
          number: '4111111111111111',
          month: 12,
          year: 1.year.from_now.year,
          verification_value: 123,
          cc_type: 'visa',
          customer: other_customer,
          payment_method: payment_method
        )
      end

      it 'returns 404 — cannot read another customer\'s cards' do
        get :show, params: { customer_id: customer.prefixed_id, id: other_card.prefixed_id }, as: :json

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'cross-store isolation' do
    let(:other_store) { spree_stores(:other) }
    let(:other_payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 3', store: other_store) }
    let!(:foreign_card) do
      Spree::CreditCard.create!(
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa',
        customer: customer,
        payment_method: other_payment_method
      )
    end

    it 'excludes cards from other stores in the index' do
      get :index, params: { customer_id: customer.prefixed_id }, as: :json

      ids = json_response['data'].map { |c| c['id'] }
      expect(ids).to include(credit_card.prefixed_id)
      expect(ids).not_to include(foreign_card.prefixed_id)
    end

    it 'cannot show a card stored against another store' do
      get :show, params: { customer_id: customer.prefixed_id, id: foreign_card.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it 'cannot delete a card stored against another store' do
      delete :destroy, params: { customer_id: customer.prefixed_id, id: foreign_card.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(Spree::CreditCard.exists?(foreign_card.id)).to be true
    end
  end
end
