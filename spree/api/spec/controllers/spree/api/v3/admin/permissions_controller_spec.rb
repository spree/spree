require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::PermissionsController, type: :controller do
  render_views

  include_context 'API v3 Admin authenticated'

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'returns the permission catalog' do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      keys = json_response['data'].map { |entry| entry['key'] }
      expect(keys).to eq(Spree.permissions.grantable_keys(:store))
    end

    # Both surfaces this feeds build something the store owns — a store role,
    # a secret key — and neither can hold another audience's keys, so offering
    # them would only produce a role that refuses to save.
    it 'omits the keys only another audience may hold' do
      get :index, as: :json

      keys = json_response['data'].map { |entry| entry['key'] }
      expect(keys).not_to include('read_seller_profile', 'write_seller_profile', 'read_seller_earnings')
      expect(keys).to include('read_sellers', 'read_payouts', 'read_commissions')
    end

    it 'lists what a seller role may hold with audience=seller' do
      get :index, params: { audience: 'seller' }, as: :json

      expect(json_response['data'].pluck('key')).to eq(Spree.permissions.grantable_keys(:seller))
    end

    it 'refuses an unknown audience' do
      get :index, params: { audience: 'customer' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'describes each entry with resource, kind, group and labels' do
      get :index, as: :json

      entry = json_response['data'].find { |e| e['key'] == 'write_orders' }
      expect(entry).to include(
        'resource' => 'orders',
        'kind' => 'write',
        'group' => 'orders',
        'label' => 'Orders'
      )
      expect(entry['description']).to be_present
      expect(entry['group_label']).to be_present
    end

    context 'with a limited staff JWT' do
      let(:staffer) do
        Spree.admin_user_class.create!(email: 'staffer@example.com', password: 'secret123').tap do |user|
          Spree::RoleUser.create!(
            user: user,
            role: Spree::Role.create!(name: 'viewer', permissions: %w[read_orders], resource: store)
          )
        end
      end
      let(:headers) do
        { 'Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(staffer, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)}" }
      end

      it 'is readable regardless of the caller grant (vocabulary, not data)' do
        get :index, as: :json

        expect(response).to have_http_status(:ok)
      end
    end

    context 'unauthenticated' do
      let(:headers) { {} }

      it 'requires an admin credential' do
        get :index, as: :json

        expect(response).to have_http_status(:unauthorized)
      end
    end
  end
end
