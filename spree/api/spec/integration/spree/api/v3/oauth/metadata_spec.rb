# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'OAuth Protected Resource Metadata', type: :request,
                                                    swagger_doc: 'api-reference/admin.yaml' do
  include_context 'API v3 Admin'

  before { Spree::Api::Oauth.register_resource(:mcp, '/api/v3/admin/mcp') }

  path '/api/v3/oauth/protected-resource/{resource_key}' do
    parameter name: :resource_key, in: :path, type: :string, required: true,
              description: 'Which protected surface: `admin` for the Admin API, `store` for customer accounts'

    get 'Discover the authorization server' do
      tags 'OAuth'
      admin_sdk_example 'oauth-discovery/protected-resource'
      produces 'application/json'
      description <<~DESC
        RFC 9728. A client given a URL it cannot reach unauthenticated reads
        this to learn which authorization server guards it and which
        permissions that server accepts.

        Unauthenticated by design: a client has to read it before it holds
        anything.

        The `store` document names the storefront's `/mcp` address and the
        scopes a customer can grant. The storefront reads it with its
        publishable API key, which selects the store. It is not found while
        the store has no storefront URL set.
      DESC

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: false,
                description: "The storefront's publishable API key. Required for `store`, ignored otherwise"
      let(:'x-spree-api-key') { nil }

      response '200', 'metadata' do
        let(:resource_key) { 'mcp' }

        schema '$ref' => '#/components/schemas/OauthProtectedResource'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['authorization_servers']).to be_present
          expect(data['scopes_supported']).to be_present
        end
      end

      response '401', 'the store document, read without a publishable API key' do
        let(:resource_key) { 'store' }
        let(:'x-spree-api-key') { 'invalid' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '404', 'no such protected surface' do
        let(:resource_key) { 'nonsense' }

        run_test!
      end
    end
  end

  path '/api/v3/oauth/authorization-server/store' do
    get "Describe a store's authorization server" do
      tags 'OAuth'
      admin_sdk_example 'oauth-discovery/store-authorization-server'
      produces 'application/json'
      description <<~DESC
        RFC 8414. For customers, a store's authorization server is its
        storefront, which serves this document as its own at
        `/.well-known/oauth-authorization-server`. The addresses in it are the
        storefront's. The publishable API key selects the store.

        Staff sign in through this installation's own authorization server,
        described at `/.well-known/oauth-authorization-server` on the API.
      DESC

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true,
                description: "The storefront's publishable API key"
      let(:'x-spree-api-key') { create_api_key(store: store, name: 'Storefront', key_type: 'publishable').token }

      before { stub_store_preferences(store, storefront_url: 'https://shop.example') }

      response '200', 'metadata' do
        strings = { type: :array, items: { type: :string } }

        schema type: :object,
               properties: {
                 issuer: { type: :string },
                 authorization_endpoint: { type: :string },
                 token_endpoint: { type: :string },
                 revocation_endpoint: { type: :string },
                 userinfo_endpoint: { type: :string, nullable: true, description: 'Always null' },
                 scopes_supported: strings,
                 response_types_supported: strings,
                 response_modes_supported: strings,
                 grant_types_supported: strings,
                 token_endpoint_auth_methods_supported: strings,
                 code_challenge_methods_supported: strings,
                 authorization_response_iss_parameter_supported: { type: :boolean },
                 resource_indicators_supported: { type: :boolean },
                 client_id_metadata_document_supported: { type: :boolean }
               },
               required: %w[issuer authorization_endpoint token_endpoint revocation_endpoint scopes_supported]

        run_test! { |response| expect(JSON.parse(response.body)['issuer']).to eq('https://shop.example') }
      end

      response '401', 'no valid publishable API key' do
        let(:'x-spree-api-key') { 'invalid' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '404', 'the store has no storefront URL set' do
        before { stub_store_preferences(store, storefront_url: nil) }

        run_test!
      end
    end
  end
end
