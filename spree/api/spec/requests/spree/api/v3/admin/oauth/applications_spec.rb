require 'spec_helper'

# The screen this feeds exists to decide whether to take access away, so it
# has to answer both halves: what the application may do, and who allowed it.
RSpec.describe 'Admin connected applications', type: :request do
  use_record_fixtures

  let(:store) { @default_store }
  let(:admin) { spree_admin_users(:admin) }
  let(:api_key) { create_api_key(name: 'API key 1', store: store, scopes: ['write_all']) }
  let(:application) do
    store.oauth_applications.create!(
      name: 'Claude', redirect_uri: 'https://example.test/cb', confidential: false
    )
  end

  before { Spree::Api::Oauth.register_resource(:mcp, '/api/v3/admin/mcp') }

  def token_for(owner, scopes: 'read_products')
    Spree::OauthAccessToken.create!(
      application: application, store: store, resource_owner: owner, scopes: scopes,
      expires_in: 2.hours.to_i, resource: Spree::Api::Oauth.resource_identifier(:mcp)
    )
  end

  def list
    get '/api/v3/admin/oauth/applications', headers: { 'X-Spree-API-Key' => api_key.plaintext_token }
    JSON.parse(response.body)
  end

  it 'names who approved the application and when' do
    token = token_for(admin)

    row = list['data'].first

    expect(row['authorized_by']).to eq(admin.actor_label)
    expect(Time.iso8601(row['authorized_at'])).to be_within(2.seconds).of(token.created_at)
  end

  # A later token refreshes an existing grant; it does not change who gave
  # it, so the oldest live consent is the one still in force.
  it 'keeps naming the original approver after a refresh' do
    first = token_for(admin)
    token_for(spree_admin_users(:other_admin))

    expect(Time.iso8601(list['data'].first['authorized_at'])).
      to be_within(2.seconds).of(first.created_at)
  end

  # A refresh token outlives the access token beside it, so a client whose
  # access has lapsed can mint another at will. Dropping it from the list
  # would leave a merchant unable to revoke something that still works —
  # the opposite of what this screen is for.
  it 'still lists an application whose access expired but can refresh' do
    token = token_for(admin)
    token.update_columns(created_at: 3.hours.ago, refresh_token: SecureRandom.hex(16))

    expect(list['data'].map { |row| row['name'] }).to include('Claude')
  end

  # The listing is every registered client, connected or not — a merchant
  # needs the one they have not connected yet as much as the one they have.
  # Whether a row is connected is what its live scopes say.
  it 'lists a registration nobody has connected' do
    store.oauth_applications.create!(
      name: 'Never connected', redirect_uri: 'https://example.test/cb', confidential: false
    )
    token_for(admin)

    expect(list['data'].map { |row| row['name'] }).to include('Claude', 'Never connected')
  end

  it 'reports no scopes for one whose access was revoked' do
    token_for(admin).update!(revoked_at: Time.current)

    row = list['data'].find { |candidate| candidate['name'] == 'Claude' }
    expect(row['scopes']).to be_empty
  end

  # A registration nobody connected and one whose access was revoked both
  # carry no scopes, so without a status the row looks unchanged after a
  # merchant presses Revoke.
  it 'says whether anything can still reach the store' do
    token_for(admin)

    row = list['data'].find { |candidate| candidate['name'] == 'Claude' }
    expect(row['connected']).to be(true)

    Spree::OauthAccessToken.last.update!(revoked_at: Time.current)

    revoked = list['data'].find { |candidate| candidate['name'] == 'Claude' }
    expect(revoked['connected']).to be(false)
  end

  it 'reports what the live tokens grant, not the registration' do
    token_for(admin, scopes: 'read_products write_orders')

    expect(list['data'].first['scopes']).to include('write_orders', 'read_products')
  end

  it 'pages, so a store with many connections is not served in one response' do
    token_for(admin)

    expect(list['meta']).to include('page', 'count', 'pages')
  end

  # A customer connects an app to their own account, not to the store.
  it 'leaves customers out of who is connected' do
    token_for(spree_customers(:jane), scopes: Spree::Api::Oauth::UCP_SCOPES.first)

    row = list['data'].find { |candidate| candidate['name'] == 'Claude' }
    expect(row).to include('connected' => false, 'scopes' => [], 'authorized_by' => nil)

    get "/api/v3/admin/oauth/applications/#{application.prefixed_id}/tokens", headers: { 'X-Spree-API-Key' => api_key.plaintext_token }
    expect(json_response['data']).to be_empty
  end

  # Known from the document it publishes about itself, not registered here.
  describe 'an assistant nobody registered' do
    let(:application) do
      Spree::OauthApplication.create!(
        uid: 'https://agent.example/oauth/client.json', name: 'agent.example: Agent', confidential: false,
        redirect_uri: 'https://agent.example/cb', client_id_metadata_materialized_at: Time.current
      )
    end
    let(:key_headers) { { 'X-Spree-API-Key' => api_key.plaintext_token } }

    def names(**filters)
      get '/api/v3/admin/oauth/applications', params: filters, headers: key_headers
      json_response['data'].pluck('name')
    end

    it 'is listed only while a staff member is connected through it' do
      token_for(spree_customers(:jane))
      expect(names).not_to include(application.name)

      token = token_for(admin)
      expect(names).to include(application.name)

      delete "/api/v3/admin/oauth/applications/#{application.prefixed_id}/tokens/#{token.prefixed_id}", headers: key_headers
      expect(response).to have_http_status(:no_content)
      expect(names).not_to include(application.name)
    end

    it 'is left out when only registered clients are asked for' do
      token_for(admin)
      store.oauth_applications.create!(name: 'Registered', redirect_uri: 'https://example.test/cb', confidential: false)

      expect(names(q: { registered: true })).to contain_exactly('Registered')
    end

    it 'cannot be changed or removed' do
      token_for(admin)

      patch "/api/v3/admin/oauth/applications/#{application.prefixed_id}", params: { redirect_uri: 'https://other.example/cb' }, headers: key_headers
      expect(response).to have_http_status(:not_found)

      delete "/api/v3/admin/oauth/applications/#{application.prefixed_id}", headers: key_headers
      expect(response).to have_http_status(:not_found)
    end
  end

  # Revoking and deleting are different operations on different things, which
  # is why revoking is the nested tokens resource: it deletes one person's
  # credentials, not the client.
  describe 'revoking one person' do
    let(:colleague) { spree_admin_users(:other_admin) }

    it 'stops that person without disconnecting their colleagues' do
      mine = token_for(admin)
      theirs = token_for(colleague)

      delete "/api/v3/admin/oauth/applications/#{application.prefixed_id}/tokens/#{mine.prefixed_id}",
             headers: { 'X-Spree-API-Key' => api_key.plaintext_token }

      expect(response).to have_http_status(:no_content)
      expect(Spree::OauthAccessToken.by_token(mine.plaintext_token)).not_to be_accessible
      expect(theirs.reload.revoked_at).to be_nil
      expect(store.oauth_applications.find_by(name: 'Claude')).to be_present
    end

    it 'lists who is connected, one entry per person' do
      token_for(admin)
      token_for(colleague)

      get "/api/v3/admin/oauth/applications/#{application.prefixed_id}/tokens",
          headers: { 'X-Spree-API-Key' => api_key.plaintext_token }

      expect(response).to have_http_status(:ok)
      owners = json_response['data'].map { |row| row['owner_id'] }
      expect(owners).to contain_exactly(admin.prefixed_id, colleague.prefixed_id)
    end
  end

  describe 'registering a client' do
    it 'creates one from a name and a callback' do
      post '/api/v3/admin/oauth/applications',
           params: { name: 'Cursor', redirect_uri: 'https://cursor.com/oauth/callback' },
           headers: { 'X-Spree-API-Key' => api_key.plaintext_token }

      expect(response).to have_http_status(:created)
      expect(store.oauth_applications.find_by(name: 'Cursor')).to be_present
    end

    # Deleting the client takes its credentials with it, unlike revoking.
    it 'deletes the registration itself' do
      delete "/api/v3/admin/oauth/applications/#{application.prefixed_id}",
             headers: { 'X-Spree-API-Key' => api_key.plaintext_token }

      expect(response).to have_http_status(:no_content)
      expect(store.oauth_applications.find_by(name: 'Claude')).to be_nil
    end
  end
end
