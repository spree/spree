require 'spree/testing_support/default_store'

# Helper module for generating JWT tokens in tests
module Spree
  module Api
    module V3
      module TestingSupport
        def self.generate_jwt(user, expiration: 1.hour.to_i, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_STORE)
          user_type = user.is_a?(Spree.admin_user_class) ? 'admin' : 'customer'
          payload = {
            user_id: user.id,
            user_type: user_type,
            jti: SecureRandom.uuid,
            iss: Spree::Api::V3::JwtAuthentication::JWT_ISSUER,
            aud: audience,
            pwv: user.try(:password_version),
            exp: Time.current.to_i + expiration
          }.compact
          secret = Spree::Api::Config[:jwt_secret_key].presence ||
                   Rails.application.credentials.jwt_secret_key ||
                   ENV['JWT_SECRET_KEY'] ||
                   Rails.application.secret_key_base
          JWT.encode(payload, secret, 'HS256')
        end
      end
    end
  end
end

shared_context 'API v3 Store' do
  let(:store) { @default_store || Spree::TestingSupport::DefaultStore.find_or_create_default_store }
  let(:api_key) { Spree::ApiKey.create!(store: store, name: 'Storefront', key_type: 'publishable', server_side: false) }
  let(:api_key_headers) { { 'x-spree-api-key' => api_key.token } }

  let(:user) do
    customer = Spree.customer_class.create!(
      store: store, email: 'shopper@example.com', password: 'secret123', first_name: 'Olivia', last_name: 'Shopper'
    )
    ship_address, bill_address = ['10 Lovely Street', '20 Lovely Street'].map do |address1|
      customer.addresses.create!(
        first_name: 'John', last_name: 'Doe', company: 'Company', address1: address1, address2: 'Northwest',
        city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118', phone: '555-555-0199'
      )
    end
    customer.update_columns(ship_address_id: ship_address.id, bill_address_id: bill_address.id)
    customer
  end
  let(:jwt_token) { Spree::Api::V3::TestingSupport.generate_jwt(user) }
  let(:bearer_headers) { api_key_headers.merge('Authorization' => "Bearer #{jwt_token}") }

  before do
    # Stubbed on both branch anchors, not just the shared base — the anchors
    # define their own `current_store` (KeyStoreContext), which would shadow
    # a stub installed on the base class. Specs stub methods on this exact
    # `store` instance, so resolution must return it by identity.
    allow_any_instance_of(Spree::Api::V3::BaseController).to receive(:current_store).and_return(store)
    allow_any_instance_of(Spree::Api::V3::Store::BaseController).to receive(:current_store).and_return(store)
    allow_any_instance_of(Spree::Api::V3::Store::ResourceController).to receive(:current_store).and_return(store)
  end
end

shared_context 'API v3 Store authenticated' do
  include_context 'API v3 Store'

  let(:headers) { bearer_headers }
end

shared_context 'API v3 Store guest' do
  include_context 'API v3 Store'

  let(:headers) { api_key_headers }
end

shared_context 'API v3 Admin' do
  let(:store) { @default_store || Spree::TestingSupport::DefaultStore.find_or_create_default_store }
  let(:secret_api_key) { Spree::ApiKey.create!(store: store, name: 'Back office', key_type: 'secret', scopes: %w[write_all]) }
  let(:api_key_headers) { { 'x-spree-api-key' => secret_api_key.plaintext_token } }

  let(:admin_user) do
    Spree.admin_user_class.create!(
      email: 'staff@example.com', password: 'secret123', first_name: 'Sarah', last_name: 'Staff'
    ).tap { |admin| Spree::RoleUser.create!(user: admin, role: Spree::Role.default_admin_role) }
  end
  let(:admin_jwt_token) { Spree::Api::V3::TestingSupport.generate_jwt(admin_user, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN) }
  let(:bearer_headers) { api_key_headers.merge('Authorization' => "Bearer #{admin_jwt_token}") }

  before do
    # See the 'API v3 Store' context — the admin anchors define their own
    # `current_store` (Admin::StoreContext), which shadows a base-class stub.
    allow_any_instance_of(Spree::Api::V3::BaseController).to receive(:current_store).and_return(store)
    allow_any_instance_of(Spree::Api::V3::Admin::BaseController).to receive(:current_store).and_return(store)
    allow_any_instance_of(Spree::Api::V3::Admin::ResourceController).to receive(:current_store).and_return(store)
  end
end

shared_context 'API v3 Admin authenticated' do
  include_context 'API v3 Admin'

  let(:headers) { bearer_headers }
end

# The marketplace seller panel. Deliberately no `current_seller` stub: the
# header and the membership lookup behind it are what these specs exist to
# exercise, so stubbing them would test nothing.
shared_context 'API v3 Seller' do
  let(:store) { @default_store || Spree::TestingSupport::DefaultStore.find_or_create_default_store }
  let(:seller) { Spree::Seller.create!(store: store, name: 'Acme Outlet', status: 'approved', terms_accepted_at: Time.current) }
  let(:seller_role) { Spree::Role.create!(name: 'Seller', resource: seller, permissions: %w[write_products]) }
  let(:seller_user) do
    Spree.admin_user_class.create!(
      email: 'seller-staff@example.com', password: 'secret123', first_name: 'Sam', last_name: 'Seller'
    ).tap { |user| seller.add_user(user, seller_role) }
  end

  let(:seller_jwt_token) do
    Spree::Api::V3::TestingSupport.generate_jwt(
      seller_user, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_SELLER
    )
  end
  let(:seller_headers) do
    { 'Authorization' => "Bearer #{seller_jwt_token}", 'X-Spree-Seller-Id' => seller.prefixed_id }
  end
end

shared_context 'API v3 Seller authenticated' do
  include_context 'API v3 Seller'

  let(:headers) { seller_headers }
end

# Authenticates as an admin whose ability is restricted to specific catalog
# permission keys, so authorization specs can assert what a limited role can
# and cannot do. Define `custom_permissions` (an array of catalog keys, e.g.
# `%w[read_orders write_products]`) in the including example. Roles are data,
# so nothing global is mutated.
shared_context 'API v3 Admin with custom permissions' do
  include_context 'API v3 Admin'

  let(:custom_permissions) { [] }
  # A role belongs to what it governs, so it must be the store under test.
  let(:custom_role) { Spree::Role.create!(name: 'limited', permissions: custom_permissions, resource: store) }
  let(:custom_admin) do
    Spree.admin_user_class.create!(
      email: 'limited-staff@example.com', password: 'secret123', first_name: 'Lee', last_name: 'Limited'
    )
  end
  let(:headers) do
    { 'Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(custom_admin, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)}" }
  end

  before do
    custom_admin.spree_roles << custom_role
  end
end

# Shared examples for common response patterns
shared_examples 'returns 200 OK' do
  it 'returns 200 status' do
    subject
    expect(response).to have_http_status(:ok)
  end
end

shared_examples 'returns 201 Created' do
  it 'returns 201 status' do
    subject
    expect(response).to have_http_status(:created)
  end
end

shared_examples 'returns 204 No Content' do
  it 'returns 204 status' do
    subject
    expect(response).to have_http_status(:no_content)
  end
end

shared_examples 'returns 401 Unauthorized' do
  it 'returns 401 status' do
    subject
    expect(response).to have_http_status(:unauthorized)
  end
end

shared_examples 'returns 403 Forbidden' do
  it 'returns 403 status' do
    subject
    expect(response).to have_http_status(:forbidden)
  end
end

shared_examples 'returns 404 Not Found' do
  it 'returns 404 status' do
    subject
    expect(response).to have_http_status(:not_found)
  end
end

shared_examples 'returns 422 Unprocessable Entity' do
  it 'returns 422 status' do
    subject
    expect(response).to have_http_status(:unprocessable_content)
  end
end

# Prosopite reports a statement only once it repeats, and most specs create a
# single record, so a list endpoint's N+1 stays invisible unless the spec
# renders several rows. Include this in every `GET #index` block with a
# `subject` that performs the request and a `let!` creating at least two
# records the serializer will render:
#
#   it_behaves_like 'a list without N+1 queries' do
#     let!(:records) { create_list(:product, 3, store: store) }
#   end
shared_examples 'a list without N+1 queries' do
  it 'renders several records without repeating a query' do
    subject

    expect(response).to have_http_status(:ok)
    expect(json_response['data'].size).to be >= 2
  end

  # Custom fields are an expand on most lists, so loading them once per row
  # only shows when the list is asked for them.
  it 'renders their custom fields without repeating a query' do
    skip 'repeats the request through the controller, so it needs a controller spec' unless is_a?(RSpec::Rails::ControllerExampleGroup)

    subject
    listed = controller.params.to_unsafe_h.except('controller', 'action', 'format')
    expand = [listed['expand'], 'custom_fields'].compact_blank.join(',')

    get controller.action_name, params: listed.merge('expand' => expand), as: :json

    expect(response).to have_http_status(:ok)
  end
end

shared_examples 'requires API key' do
  context 'without API key' do
    let(:headers) { {} }

    it 'returns 401 unauthorized' do
      subject
      expect(response).to have_http_status(:unauthorized)
      expect(json_response[:error]).to include('API key')
    end
  end
end

shared_examples 'requires authentication' do
  context 'without JWT token' do
    let(:headers) { api_key_headers }

    it 'returns 401 unauthorized' do
      subject
      expect(response).to have_http_status(:unauthorized)
    end
  end
end
