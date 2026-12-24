require 'spec_helper'

RSpec.describe Spree::Api::V3::Seller::MarketsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Seller'

  let(:seller_user) do
    Spree.admin_user_class.create!(email: 'seller-staffer@example.com', password: 'secret123').tap { |user| seller.add_user(user, seller_role) }
  end
  let(:seller_role) { Spree::Role.create!(name: 'Seller', resource: seller, permissions: %w[read_products]) }
  let(:token) do
    Spree::Api::V3::TestingSupport.generate_jwt(
      seller_user, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_SELLER
    )
  end

  let!(:europe) do
    Spree::Market.create!(
      countries: [Spree::Country.by_iso('FR')],
      currency: 'USD',
      default_locale: 'en',
      store: store,
      name: 'Europe'
    )
  end

  before do
    request.headers['Authorization'] = "Bearer #{token}"
    request.headers['X-Spree-Seller-Id'] = seller.prefixed_id
  end

  describe 'GET #index' do
    it "lists the store's markets so a seller can say where a product may be sold" do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('id')).to include(europe.prefixed_id)
    end

    it "leaves out another store's markets" do
      elsewhere = Spree::Market.create!(
        countries: [Spree::Country.by_iso('DE')],
        name: 'Market 2',
        currency: 'USD',
        default_locale: 'en',
        store: spree_stores(:other)
      )

      get :index, as: :json

      expect(json_response['data'].pluck('id')).not_to include(elsewhere.prefixed_id)
    end

    it 'expands countries in the shape the rest of the Seller API sends' do
      get :index, params: { expand: 'countries' }, as: :json

      country = json_response['data'].find { |market| market['id'] == europe.prefixed_id }['countries'].first
      expect(country).to include('iso')
      expect(country).not_to include('name')
    end

    it_behaves_like 'a list without N+1 queries' do
      subject { get :index, as: :json }
    end
  end
end
