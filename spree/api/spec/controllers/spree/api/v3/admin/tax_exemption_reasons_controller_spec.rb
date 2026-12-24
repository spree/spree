require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::TaxExemptionReasonsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:reason) { Spree::TaxExemptionReason.create!(name: 'Reseller (wholesale)', code: 'G') }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'returns the store reasons with their codes' do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data']).to include(include('id' => reason.prefixed_id, 'code' => 'G'))
    end

    it 'excludes another store\'s reasons' do
      other = Spree::TaxExemptionReason.create!(name: 'Tax Exemption Reason 2', code: 'REASON_2', store: spree_stores(:other))

      get :index, as: :json

      expect(json_response['data'].map { |r| r['id'] }).not_to include(other.prefixed_id)
    end

    # The certificate form picks from this list.
    context 'with a key that manages customers but not settings' do
      let(:customers_key) do
        Spree::ApiKey.create!(
          name: 'API key 1',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: %w[read_customers write_customers]
        )
      end
      let(:headers) { { 'x-spree-api-key' => customers_key.plaintext_token } }

      it 'reads the reasons' do
        get :index, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].map { |r| r['id'] }).to include(reason.prefixed_id)
      end

      it 'cannot change them' do
        patch :update, params: { id: reason.prefixed_id, name: 'Resale' }, as: :json

        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'as a staffer whose role manages customers but not settings' do
      let(:staffer) do
        Spree.admin_user_class.create!(email: 'staffer@example.com', password: 'secret123').tap do |user|
          Spree::RoleUser.create!(
            user: user,
            role: Spree::Role.create!(name: 'customers', permissions: %w[read_customers write_customers], resource: store)
          )
        end
      end
      let(:headers) do
        { 'Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(staffer, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)}" }
      end

      before { request.headers['X-Spree-Api-Key'] = nil }

      it 'reads the reasons and each one' do
        get :index, as: :json
        expect(json_response['data'].map { |r| r['id'] }).to include(reason.prefixed_id)

        get :show, params: { id: reason.prefixed_id }, as: :json
        expect(response).to have_http_status(:ok)
      end

      it 'cannot create one' do
        post :create, params: { name: 'Federal government', code: 'A' }, as: :json

        expect(response).to have_http_status(:forbidden)
      end
    end
  end

  describe 'POST #create' do
    it 'creates a reason' do
      expect { post :create, params: { name: 'Federal government', code: 'A' }, as: :json }.
        to change(store.tax_exemption_reasons, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(json_response).to include('name' => 'Federal government', 'code' => 'A', 'active' => true)
    end

    it 'rejects a code the store already uses' do
      post :create, params: { name: 'Another resale', code: 'G' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'PATCH #update' do
    it 'renames the reason' do
      patch :update, params: { id: reason.prefixed_id, name: 'Resale' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(reason.reload.name).to eq('Resale')
    end

    it 'changes the code of a reason a certificate records' do
      Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-1',
        company: Spree::Company.create!(name: 'Acme Corp 1', store: store),
        tax_exemption_reason: reason
      )

      patch :update, params: { id: reason.prefixed_id, code: 'n' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(reason.reload.code).to eq('N')
    end
  end

  describe 'DELETE #destroy' do
    it 'deletes an unused reason' do
      expect { delete :destroy, params: { id: reason.prefixed_id }, as: :json }.
        to change(Spree::TaxExemptionReason, :count).by(-1)
    end

    it 'refuses to delete a reason a certificate records' do
      Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-2',
        company: Spree::Company.create!(name: 'Acme Corp 2', store: store),
        tax_exemption_reason: reason
      )

      expect { delete :destroy, params: { id: reason.prefixed_id }, as: :json }.
        not_to change(Spree::TaxExemptionReason, :count)
      expect(response).to have_http_status(:unprocessable_content)
    end
  end
end
