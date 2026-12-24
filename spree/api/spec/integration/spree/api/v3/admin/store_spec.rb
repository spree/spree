# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Store API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  include_context 'API v3 Admin'

  let(:Authorization) { "Bearer #{admin_jwt_token}" }

  let(:store) { @default_store }
  let!(:market) do
    Spree::Market.create!(
      countries: [Spree::Country.by_iso('FR')],
      name: 'Market 1',
      currency: 'USD',
      default_locale: 'en',
      store: store
    )
  end

  # Reload to drop any in-memory mutations left over from earlier rolled-back
  # examples (the shared `@default_store` AR instance survives the suite).
  before { store.reload }

  path '/api/v3/admin/store' do
    get 'Get the current store' do
      tags 'Settings'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns the current store configuration. The store is resolved from the request context (host or admin selection); there is no `id` parameter.'
      admin_scope :read, :settings

      admin_sdk_example 'store/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'

      response '200', 'current store' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        schema '$ref' => '#/components/schemas/Store'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(store.prefixed_id)
          expect(data['id']).to start_with('store_')
          expect(data['name']).to eq(store.name)
          expect(data['url']).to eq(store.storefront_url)
          expect(data['default_country_code']).to eq(store.default_country_code)
          expect(data['setup_tasks'].map { |t| t['name'] }).to eq(
            %w[setup_business_entity setup_address setup_payment_method add_products set_customer_support_email
               setup_taxes_collection setup_storefront]
          )
          expect(data['setup_tasks']).to all(match('name' => be_a(String), 'done' => be_in([true, false])))
        end
      end

      response '401', 'unauthorized' do
        let(:'x-spree-api-key') { 'invalid' }
        let(:Authorization) { 'Bearer invalid' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    patch 'Update the current store' do
      tags 'Settings'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Updates the current store configuration.'
      admin_scope :write, :settings

      admin_sdk_example 'store/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      request_body_for

      response '200', 'store updated' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { name: 'Renamed Store' } }

        schema '$ref' => '#/components/schemas/Store'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('Renamed Store')
          expect(data['id']).to eq(store.prefixed_id)
        end
      end

      response '422', 'validation error' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { name: '' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  # Saving a settings page PATCHes the whole store. The store's legacy currency
  # and locale columns lag behind the default market once it is edited in
  # Settings → Markets, and that save must not write them back onto it.
  describe 'updating the store' do
    # The shared context stubs `current_store` to `store` and the PATCH saves
    # it, so use a freshly loaded copy rather than the shared `@default_store`.
    let(:store) { Spree::Store.find(@default_store.id) }
    let(:default_market) { Spree::Market.find_by!(store_id: store.id, default: true) }

    before { default_market.update!(currency: 'EUR', default_locale: 'nl', supported_locales: 'en,nl') }

    it 'leaves the default market currency and locales untouched' do
      expect(Spree::Store.where(id: store.id).pick(:default_currency, :default_locale)).not_to eq(%w[EUR nl])

      patch '/api/v3/admin/store',
            params: { mail_from_address: 'shop@example.com' },
            headers: bearer_headers,
            as: :json

      expect(response).to have_http_status(:ok)
      default_market.reload
      expect(default_market.currency).to eq('EUR')
      expect(default_market.default_locale).to eq('nl')
      expect(default_market.supported_locales_list).to eq(%w[en nl])
    end
  end
end
