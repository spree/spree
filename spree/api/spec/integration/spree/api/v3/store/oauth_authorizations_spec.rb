# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Customer OAuth Consent API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  include_context 'API v3 Store'

  let(:'x-spree-api-key') { api_key.token }
  let(:Authorization) { "Bearer #{jwt_token}" }
  let(:application) do
    store.oauth_applications.create!(name: 'Shopping Agent', redirect_uri: 'https://agent.example/callback', confidential: false)
  end
  let(:client_id) { application.uid }
  let(:redirect_uri) { application.redirect_uri }
  let(:response_type) { 'code' }
  let(:scope) { 'dev.ucp.shopping.order:read dev.ucp.shopping.cart:manage' }
  let(:state) { 'af0ifjsldkj' }
  let(:code_challenge) { 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM' }
  let(:code_challenge_method) { 'S256' }
  let(:resource) { 'https://shop.example/mcp' }

  before { stub_store_preferences(store, storefront_url: 'https://shop.example') }

  def self.authorization_parameters
    parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
    parameter name: 'Authorization', in: :header, type: :string, required: true
    parameter name: :client_id, in: :query, type: :string, required: true, description: "The application's client id"
    parameter name: :redirect_uri, in: :query, type: :string, required: true, description: 'Must match what the application registered'
    parameter name: :response_type, in: :query, type: :string, required: true, description: 'Always `code`'
    parameter name: :scope, in: :query, type: :string, required: false,
              description: 'Space-delimited scopes, such as `dev.ucp.shopping.order:read`. Any other kind of scope is ignored'
    parameter name: :state, in: :query, type: :string, required: false
    parameter name: :code_challenge, in: :query, type: :string, required: false, description: 'PKCE challenge. Required: these clients are public'
    parameter name: :code_challenge_method, in: :query, type: :string, required: false, description: 'Always `S256`'
    parameter name: :resource, in: :query, type: :string, required: false, description: "RFC 8707: the storefront's `/mcp` address"
  end

  path '/api/v3/store/oauth/authorize' do
    get 'Describe what an application is asking for' do
      tags 'Customers'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        What the storefront's consent page shows a signed-in customer when an
        application, such as a shopping agent, asks to act for them: its name,
        the scopes it wants and the storefront address the access is for.

        The browser arrives at the storefront's `/account/authorize` with these
        parameters in the address. Pass them on unchanged. An application
        chooses its own name, so also show the host of `client_id` when that is
        an address.
      DESC

      sdk_example 'oauth-consent/show'
      authorization_parameters

      response '200', 'the request described' do
        schema '$ref' => '#/components/schemas/OauthConsentRequest'

        run_test! { |response| expect(JSON.parse(response.body)['client_name']).to eq('Shopping Agent') }
      end

      response '401', 'no signed-in customer' do
        let(:Authorization) { '' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '404', 'unknown application' do
        let(:client_id) { 'unknown' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '422', 'an address this store does not serve, or no scope a customer can grant' do
        let(:resource) { 'https://elsewhere.example/mcp' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    post "Approve an application's request" do
      tags 'Customers'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Gives the application access to the customer's account in this store,
        limited to the scopes it asked for. Answers with the address to send the
        browser to, which carries the code the application exchanges for its
        token.
      DESC

      sdk_example 'oauth-consent/approve'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      request_body_for

      let(:body) do
        { client_id: client_id, redirect_uri: redirect_uri, response_type: response_type, scope: scope, state: state,
          code_challenge: code_challenge, code_challenge_method: code_challenge_method, resource: resource }
      end

      response '200', 'approved' do
        schema '$ref' => '#/components/schemas/OauthRedirect'

        run_test! { |response| expect(JSON.parse(response.body)['redirect_uri']).to include('code=') }
      end

      response '422', 'the request cannot be approved' do
        let(:resource) { 'https://elsewhere.example/mcp' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    delete "Deny an application's request" do
      tags 'Customers'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Answers with the address to send the browser to, which tells the application the customer declined.'

      sdk_example 'oauth-consent/deny'
      authorization_parameters

      response '200', 'denied' do
        schema '$ref' => '#/components/schemas/OauthRedirect'

        run_test! { |response| expect(JSON.parse(response.body)['redirect_uri']).to include('error=access_denied') }
      end
    end
  end

  path '/api/v3/store/oauth/token' do
    post 'Exchange a code or refresh token' do
      tags 'Customers'
      consumes 'application/x-www-form-urlencoded'
      produces 'application/json'
      security [api_key: []]
      description <<~DESC
        The token endpoint of your store's authorization server. An application
        calls `/oauth/token` on your storefront, which passes the request on
        here, and gives the application the answer unchanged. Pass on the body
        and any `Authorization` header as they came, with your publishable API
        key and the caller's address in `X-Spree-Buyer-IP`.

        Requests, answers and errors have the form OAuth 2.0 defines (RFC 6749).
        A code or refresh token issued for another store, or to a staff member,
        is refused with `invalid_grant`.
      DESC

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true

      response '200', 'token issued' do
        schema type: :object,
               properties: {
                 access_token: { type: :string },
                 token_type: { type: :string },
                 expires_in: { type: :integer, description: 'In seconds' },
                 refresh_token: { type: :string },
                 scope: { type: :string, description: 'Space-delimited' },
                 created_at: { type: :integer, description: 'Unix time' }
               },
               required: %w[access_token token_type expires_in refresh_token scope created_at]

        before do
          code = application.access_grants.create!(
            resource_owner: user, redirect_uri: redirect_uri, expires_in: 600, scopes: scope, resource: resource,
            code_challenge: code_challenge, code_challenge_method: 'S256'
          ).plaintext_token

          post '/api/v3/store/oauth/token',
               params: { grant_type: 'authorization_code', code: code, client_id: client_id, redirect_uri: redirect_uri,
                         code_verifier: 'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk' },
               headers: { 'x-spree-api-key' => api_key.token }
        end

        it('returns a token') { expect(response).to have_http_status(:ok) }
      end

      response '400', 'the code or refresh token is not valid here' do
        schema type: :object,
               properties: { error: { type: :string }, error_description: { type: :string } },
               required: %w[error error_description]

        before do
          post '/api/v3/store/oauth/token',
               params: { grant_type: 'authorization_code', code: 'unknown', client_id: client_id, redirect_uri: redirect_uri,
                         code_verifier: 'x' * 43 },
               headers: { 'x-spree-api-key' => api_key.token }
        end

        it('refuses it') { expect(response).to have_http_status(:bad_request) }
      end
    end
  end

  path '/api/v3/store/oauth/revoke' do
    post 'Revoke a token' do
      tags 'Customers'
      consumes 'application/x-www-form-urlencoded'
      produces 'application/json'
      security [api_key: []]
      description <<~DESC
        The revocation endpoint of your store's authorization server (RFC 7009),
        for the application itself to end its access. An application calls
        `/oauth/revoke` on your storefront, which passes the request on here. A
        customer disconnects an application through
        `/api/v3/store/customers/me/oauth_grants` instead.

        A token this store does not know is answered as a revoked one.
      DESC

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true

      response '200', 'revoked' do
        schema type: :object, description: 'Always empty'

        before do
          post '/api/v3/store/oauth/revoke', params: { token: 'unknown', client_id: client_id }, headers: { 'x-spree-api-key' => api_key.token }
        end

        it('answers with nothing') { expect(response).to have_http_status(:ok) }
      end
    end
  end

  path '/api/v3/store/customers/me/oauth_grants' do
    get 'List connected applications' do
      tags 'Customers'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns the applications that can act for the customer in this store, one entry per application, most recent first.'

      sdk_example 'customer-oauth-grants/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      parameter name: :page, in: :query, type: :integer, required: false
      parameter name: :limit, in: :query, type: :integer, required: false

      before { application.access_tokens.create!(resource_owner: user, scopes: scope, expires_in: 3600) }

      response '200', 'applications found' do
        schema type: :object,
               properties: {
                 data: { type: :array, items: { '$ref' => '#/components/schemas/OauthGrant' } },
                 meta: { '$ref' => '#/components/schemas/PaginationMeta' }
               }

        run_test! { |response| expect(JSON.parse(response.body)['data'].first['client_name']).to eq('Shopping Agent') }
      end
    end
  end

  path '/api/v3/store/customers/me/oauth_grants/{id}' do
    delete 'Disconnect an application' do
      tags 'Customers'
      security [api_key: [], bearer_auth: []]
      description "Ends all of the application's access to the customer's account in this store, from its next request."

      sdk_example 'customer-oauth-grants/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true

      response '204', 'disconnected' do
        let(:id) { application.access_tokens.create!(resource_owner: user, scopes: scope, expires_in: 3600).prefixed_id }

        run_test!
      end

      response '404', 'not found' do
        let(:id) { 'oauthtok_unknown' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
