require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Customers::PaymentSourcesController, type: :controller do
  render_views

  include_context 'API v3 Admin authenticated'

  let(:customer) { create(:user) }
  let(:payment_method) { create(:check_payment_method, store: store) }
  let!(:payment_source) { create(:payment_source, customer: customer, payment_method: payment_method, gateway_payment_profile_id: 'SRC1') }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    subject { get :index, params: { customer_id: customer.prefixed_id, expand: 'payment_method' }, as: :json }

    before do
      create(:payment_source, customer: customer, payment_method: create(:check_payment_method, store: store),
                              gateway_payment_profile_id: 'SRC2')
    end

    it_behaves_like 'a list without N+1 queries'
  end

  describe 'DELETE #destroy' do
    it 'takes the source off the customer and asks its provider to remove it' do
      expect do
        delete :destroy, params: { customer_id: customer.prefixed_id, id: payment_source.prefixed_id }, as: :json
      end.to have_enqueued_job(Spree::Payments::RemoveSavedCardJob).with(payment_source.id, 'Spree::PaymentSource')

      expect(response).to have_http_status(:no_content)
      expect(payment_source.reload.customer).to be_nil
    end

    context 'with a key that only reads customers' do
      let(:customers_key) { create(:api_key, :secret, store: store, scopes: ['read_customers']) }
      let(:headers) { { 'x-spree-api-key' => customers_key.plaintext_token } }

      it 'refuses to remove it' do
        delete :destroy, params: { customer_id: customer.prefixed_id, id: payment_source.prefixed_id }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(payment_source.reload.customer).to eq(customer)
      end
    end
  end
end
