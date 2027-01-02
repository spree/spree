require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::PoliciesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
  end

  let!(:return_policy) do
    Spree::Policy.create!(
      owner: store,
      name: 'Return Policy',
      slug: 'return-policy',
      body: 'You can return within 30 days.'
    )
  end
  let!(:privacy_policy) do
    Spree::Policy.create!(
      owner: store,
      name: 'Privacy Policy',
      slug: 'privacy-policy',
      body: 'We respect your privacy.'
    )
  end

  describe 'GET #index' do
    it 'returns policies for the store' do
      get :index

      expect(response).to have_http_status(:ok)
      slugs = json_response['data'].map { |p| p['slug'] }
      expect(slugs).to include('return-policy', 'privacy-policy')
    end

    it 'returns policy attributes' do
      get :index

      policy = json_response['data'].find { |p| p['slug'] == 'return-policy' }
      expect(policy['id']).to start_with('pol_')
      expect(policy['name']).to eq('Return Policy')
      expect(policy['slug']).to eq('return-policy')
    end

    it 'orders by name' do
      get :index

      names = json_response['data'].map { |p| p['name'] }
      expect(names).to eq(names.sort)
    end

    it 'does not return policies from other stores' do
      other_store = spree_stores(:other)
      Spree::Policy.create!(owner: other_store, name: 'Other Policy', slug: 'other-policy')

      get :index

      slugs = json_response['data'].map { |p| p['slug'] }
      expect(slugs).not_to include('other-policy')
    end

    # A seller's policies belong to the seller, and are read through the
    # seller — never mixed into the store's own list.
    it 'does not return a seller’s policies' do
      seller = spree_sellers(:newcomer)
      Spree::Policy.create!(owner: seller, name: 'Seller Returns', slug: 'seller-returns')

      get :index

      slugs = json_response['data'].map { |p| p['slug'] }
      expect(slugs).not_to include('seller-returns')
    end

    it 'exposes when the policy was last updated' do
      get :index

      policy = json_response['data'].find { |p| p['slug'] == 'return-policy' }
      expect(policy['updated_at']).to be_present
    end
  end

  describe 'GET #show' do
    it 'returns a policy by slug' do
      get :show, params: { id: 'return-policy' }

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to start_with('pol_')
      expect(json_response['name']).to eq('Return Policy')
      expect(json_response['slug']).to eq('return-policy')
      expect(json_response['body']).to include('return within 30 days')
    end

    it 'returns a policy by prefixed ID' do
      get :show, params: { id: return_policy.prefixed_id }

      expect(response).to have_http_status(:ok)
      expect(json_response['name']).to eq('Return Policy')
    end

    it 'returns 404 for non-existent policy' do
      get :show, params: { id: 'non-existent-policy' }

      expect(response).to have_http_status(:not_found)
    end

    it 'returns 404 for a raw integer id' do
      get :show, params: { id: return_policy.id.to_s }

      expect(response).to have_http_status(:not_found)
    end

    context 'after a slug rename' do
      before { return_policy.update!(slug: 'returns') }

      it 'resolves the old slug and returns the current one' do
        get :show, params: { id: 'return-policy' }

        expect(response).to have_http_status(:ok)
        expect(json_response['id']).to eq(return_policy.prefixed_id)
        expect(json_response['slug']).to eq('returns')
      end

      it 'resolves the old slug when the request is in another locale' do
        store.default_market.update!(default_locale: 'en', supported_locales: %w[en fr])
        store.reload
        request.headers['x-spree-locale'] = 'fr'

        get :show, params: { id: 'return-policy' }

        expect(response).to have_http_status(:ok)
        expect(json_response['slug']).to eq('returns')
      end

      it 'returns 404 for an old slug of a seller policy' do
        seller_policy = Spree::Policy.create!(owner: spree_sellers(:newcomer), name: 'Seller Returns')
        seller_policy.update!(slug: 'seller-refunds')

        get :show, params: { id: 'seller-returns' }

        expect(response).to have_http_status(:not_found)
      end

      it "returns 404 for an old slug of another store's policy" do
        foreign = Spree::Policy.create!(owner: spree_stores(:other), name: 'Shipping Terms')
        foreign.update!(slug: 'delivery-terms')

        get :show, params: { id: 'shipping-terms' }

        expect(response).to have_http_status(:not_found)
      end
    end
  end
end
