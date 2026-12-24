require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Orders::TaxIdentifiersController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:order) { spree_orders(:placed) }
  let(:vat_number) { eu_vat_number(0) }

  before { request.headers.merge!(headers) }

  describe 'GET #show' do
    it 'returns the snapshot with the verdict and the evidence behind it' do
      Spree::TaxIdentifier.create!(
        owner: order, kind: 'eu_vat', value: vat_number, source: 'customer', validation_status: 'verified',
        validated_at: Time.current, validation_evidence: { 'registry' => 'vies', 'name' => 'Musterfirma GmbH' }
      )

      get :show, params: { order_id: order.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['kind']).to eq('eu_vat')
      expect(json_response['value']).to eq(vat_number)
      # The fields the store serializer withholds — why staff come here.
      expect(json_response['validation_status']).to eq('verified')
      expect(json_response['validation_evidence']['registry']).to eq('vies')
      expect(json_response['source']).to eq('customer')
      expect(json_response['order_id']).to eq(order.prefixed_id)
    end

    it '404s on a consumer sale, which carries no registration' do
      get :show, params: { order_id: order.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it '404s on an order from another store' do
      other_order = Spree::Order.create!(email: 'buyer@example.com', store: spree_stores(:other), status: 'placed', completed_at: Time.current)
      Spree::TaxIdentifier.create!(owner: other_order, kind: 'eu_vat', value: vat_number, source: 'customer')

      get :show, params: { order_id: other_order.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  it 'does not route a write — the snapshot is what the invoice says' do
    expect {
      patch :update, params: { order_id: order.prefixed_id, value: eu_vat_number(1) },
                     as: :json
    }.to raise_error(ActionController::UrlGenerationError)
  end
end
