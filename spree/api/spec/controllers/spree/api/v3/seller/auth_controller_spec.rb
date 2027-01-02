require 'spec_helper'

RSpec.describe Spree::Api::V3::Seller::AuthController, type: :controller do
  render_views

  include_context 'API v3 Seller'

  before do
    seller_user.update!(password: 'secret123', password_confirmation: 'secret123')
  end

  describe 'POST #create' do
    # The response serializes the signed-in user, and the registry key for that
    # is `admin_admin_user_serializer` — the shorter name resolves to nothing,
    # so every seller login used to raise before this spec existed.
    it 'signs a seller in' do
      post :create, params: { email: seller_user.email, password: 'secret123' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['token']).to be_present
      expect(json_response['user']['email']).to eq(seller_user.email)
    end

    # The panel cannot make any other request until it knows which seller to
    # name in X-Spree-Seller-Id.
    it 'returns the sellers the user may act for' do
      post :create, params: { email: seller_user.email, password: 'secret123' }, as: :json

      expect(json_response['sellers'].pluck('id')).to eq([seller.prefixed_id])
    end

    # The panel adopts the account's saved language from this payload at
    # sign-in — that is what carries the choice to a second browser, where
    # localStorage has nothing. Serialized with the account serializer for
    # exactly this; the team shape has no locale.
    it 'returns the language the account chose' do
      seller_user.update!(selected_locale: 'de')

      post :create, params: { email: seller_user.email, password: 'secret123' }, as: :json

      expect(json_response['user']['selected_locale']).to eq('de')
    end

    it 'refuses a store staff member who runs no seller' do
      staff = Spree.admin_user_class.create!(
        email: 'admin1@example.com',
        first_name: 'Ada',
        last_name: 'Admin',
        password: 'secret123',
        password_confirmation: 'secret123'
      ).tap { |admin| Spree::RoleUser.create!(user: admin, role: Spree::Role.default_admin_role) }

      post :create, params: { email: staff.email, password: 'secret123' }, as: :json

      expect(response).to have_http_status(:unauthorized)
    end
  end
  # The same origin rule as the admin sign-in: a page the store does not
  # allow cannot trade a seller's cookie for an access token.
  describe 'request origin' do
    let(:refresh_token) do
      Spree::RefreshToken.create!(
        expires_at: Spree::RefreshToken.default_expiry.from_now,
        user: seller_user,
        audience: 'seller_api'
      )
    end

    before do
      request.cookie_jar.signed[Spree::Api::V3::Seller::AuthCookies::REFRESH_COOKIE_NAME] = refresh_token.token
      request.headers['Sec-Fetch-Site'] = 'cross-site'
    end

    it 'refuses a refresh from a page on an origin the store does not allow' do
      request.headers['Origin'] = 'https://attacker.example'

      post :refresh

      expect(response).to have_http_status(:forbidden)
    end

    it 'refuses a login from a page on an origin the store does not allow' do
      request.headers['Origin'] = 'https://attacker.example'

      post :create, params: { email: seller_user.email, password: 'secret123' }, as: :json

      expect(response).to have_http_status(:forbidden)
    end

    it 'answers a page on one of the store allowed origins' do
      Spree::AllowedOrigin.create!(store: store, origin: 'https://sellers.example.com')
      request.headers['Origin'] = 'https://sellers.example.com'

      post :refresh

      expect(response).to have_http_status(:ok)
    end
  end
end
