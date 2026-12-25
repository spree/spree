require 'spec_helper'

RSpec.describe "A customer's connected applications", type: :request do
  use_record_fixtures

  let(:store) { @default_store }
  let(:customer) { create_customer(email: 'connected@example.com') }
  let(:api_key) { create_api_key(store: store, name: 'Storefront', key_type: 'publishable') }
  let(:application) { register('Agent') }
  let(:scope) { 'dev.ucp.shopping.order:read' }
  let(:headers) do
    { 'X-Spree-Api-Key' => api_key.token, 'Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(customer)}" }
  end

  def register(name)
    store.oauth_applications.create!(name: name, redirect_uri: 'https://agent.example/cb', confidential: false)
  end

  def token_for(owner = customer, client: application, **attributes)
    client.access_tokens.create!(resource_owner: owner, scopes: scope, expires_in: 3600, use_refresh_token: true, **attributes)
  end

  def listed
    get '/api/v3/store/customers/me/oauth_grants', headers: headers
    expect(response).to have_http_status(:ok)
    response.parsed_body['data']
  end

  def disconnect(token)
    delete "/api/v3/store/customers/me/oauth_grants/#{token.prefixed_id}", headers: headers
  end

  it_behaves_like 'a list without N+1 queries' do
    subject { get '/api/v3/store/customers/me/oauth_grants', headers: headers }

    let(:json_response) { response.parsed_body }

    before { %w[One Two Three].each { |name| token_for(client: register(name)) } }
  end

  it 'lists each application once, without its token' do
    token_for
    token = token_for
    other = token_for(client: register('Other'))

    expect(listed.pluck('id')).to contain_exactly(token.prefixed_id, other.prefixed_id)
    expect(listed.find { |grant| grant['id'] == token.prefixed_id }).to eq(
      'id' => token.prefixed_id, 'client_name' => 'Agent', 'client_id' => application.uid,
      'scopes' => [scope]
    )
  end

  it "leaves out other people's, other stores' and ended access" do
    other_store = create_store(name: 'Other', url: 'other.example.com', code: 'other-storefront')
    token_for(spree_customers(:jane))
    token_for(spree_admin_users(:admin))
    token_for(store: other_store)
    token_for.revoke

    expect(listed).to be_empty
  end

  it 'ends all access of the application, for this customer only' do
    first = token_for
    second = token_for
    code = application.access_grants.create!(
      resource_owner: customer, redirect_uri: application.redirect_uri, expires_in: 600, scopes: scope, store: store
    )
    kept = [token_for(spree_customers(:jane)), token_for(client: register('Other'))]

    disconnect(second)

    expect(response).to have_http_status(:no_content)
    expect([first, second, code].map { |record| record.reload.revoked? }).to all(be(true))
    expect(kept.map { |record| record.reload.revoked? }).to all(be(false))
  end

  it 'works from a list read before the application refreshed its token' do
    listed_token = token_for
    refreshed = token_for
    listed_token.revoke

    disconnect(listed_token)

    expect(response).to have_http_status(:no_content)
    expect(refreshed.reload).to be_revoked
  end

  it "does not find another customer's" do
    token = token_for(spree_customers(:jane))

    disconnect(token)

    expect(response).to have_http_status(:not_found)
    expect(token.reload).not_to be_revoked
  end

  it 'refuses a session from before staff changed the email' do
    headers
    customer.changed_by_staff = true
    customer.update!(email: 'rightful@example.com')
    token = token_for

    disconnect(token)
    expect(response).to have_http_status(:unauthorized)
    expect(token.reload).not_to be_revoked

    get '/api/v3/store/customers/me/oauth_grants', headers: headers
    expect(response).to have_http_status(:unauthorized)
  end

  it 'needs a signed-in customer' do
    get '/api/v3/store/customers/me/oauth_grants', headers: headers.except('Authorization')

    expect(response).to have_http_status(:unauthorized)
  end
end
