# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Markets API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  include_context 'API v3 Admin'

  let(:Authorization) { "Bearer #{admin_jwt_token}" }
  let!(:country) { Spree::Country.by_iso('DE') }
  let!(:other_country) { Spree::Country.by_iso('FR') }
  let!(:market) { Spree::Market.create!(currency: 'USD', default_locale: 'en', store: store, name: 'EU', countries: [country]) }

  # `Spree::MarketCountry` validates that the country is covered by a shipping
  # zone with an active shipping method (see `country_covered_by_shipping_zone`).
  # Covers the countries this spec assigns directly through the API.
  before do
    # Delivery methods are worldwide by default; one method covers all countries.
    unless Spree::DeliveryMethod.exists?(delivery_zone_id: nil)
      Spree::DeliveryMethod.create!(
        name: 'UPS Ground 1',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
      )
    end
  end

  path '/api/v3/admin/markets' do
    get 'List markets' do
      tags 'Markets'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Returns the markets configured for the current store. Markets are
        store-scoped and ordered by `position` (an `acts_as_list` column —
        update the order via `PATCH /markets/{id}` with `position`).
      DESC
      admin_scope :read, :settings

      admin_sdk_example 'markets/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :page, in: :query, type: :integer, required: false
      parameter name: :limit, in: :query, type: :integer, required: false
      filter_parameters_for
      parameter name: :sort, in: :query, type: :string, required: false
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to embed. Supported: `countries`.'

      response '200', 'markets found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        schema SwaggerSchemaHelpers.paginated('Market')

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data'].pluck('id')).to include(market.prefixed_id)
        end
      end
    end

    post 'Create a market' do
      tags 'Markets'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Creates a new market for the current store.

        - `country_codes` accepts 2-letter ISO country codes (e.g. `["DE", "FR"]`);
          the market must contain at least one country. Unknown codes are
          silently dropped.
        - `supported_locales` accepts an array of locale codes; the
          `default_locale` is always implicitly included.
        - Setting `default: true` automatically demotes the previous default
          market in the store.
      DESC
      admin_scope :write, :settings

      admin_sdk_example 'markets/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '201', 'market created' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) do
          {
            name: 'France only',
            currency: 'EUR',
            default_locale: 'fr',
            supported_locales: ['fr', 'en'],
            tax_inclusive: true,
            country_codes: [other_country.iso]
          }
        end

        schema '$ref' => '#/components/schemas/Market'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('France only')
          expect(data['currency']).to eq('EUR')
          expect(data['tax_inclusive']).to be true
          expect(data['supported_locales']).to match_array(%w[en fr])
          expect(data['country_codes']).to eq(['FR'])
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

  path '/api/v3/admin/markets/{id}' do
    parameter name: :id, in: :path, type: :string, required: true

    get 'Get a market' do
      tags 'Markets'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      admin_scope :read, :settings

      admin_sdk_example 'markets/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :expand, in: :query, type: :string, required: false

      response '200', 'market found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { market.prefixed_id }

        schema '$ref' => '#/components/schemas/Market'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(market.prefixed_id)
        end
      end

      response '404', 'market not found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { 'market_nonexistent' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    patch 'Update a market' do
      tags 'Markets'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Updates an existing market. Pass `country_codes` to replace the
        market's country list (full-set update), `supported_locales` to
        replace the supported locales, or `position` to reorder the market
        within the store.

        Setting `default: true` automatically demotes the previous default.
      DESC
      admin_scope :write, :settings

      admin_sdk_example 'markets/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'market updated' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { market.prefixed_id }
        let(:body) { { name: 'European Union', tax_inclusive: true } }

        schema '$ref' => '#/components/schemas/Market'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('European Union')
          expect(data['tax_inclusive']).to be true
        end
      end

      response '422', 'validation error' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { market.prefixed_id }
        let(:body) { { name: '' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    delete 'Delete a market' do
      tags 'Markets'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Soft-deletes the market (sets `deleted_at`). The default market and
        the last remaining market in a store cannot be deleted — both return
        422 with a `validation_error`.
      DESC
      admin_scope :write, :settings

      admin_sdk_example 'markets/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '204', 'market deleted' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        # Create a second market so the target isn't the last one in the store.
        let!(:second_market) do
          Spree::Market.create!(
            currency: 'USD',
            default_locale: 'en',
            store: store,
            name: 'ROW',
            countries: [other_country]
          )
        end
        let(:id) { market.prefixed_id }

        run_test!
      end

      response '422', 'cannot delete default or last market' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { store.default_market.prefixed_id }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
