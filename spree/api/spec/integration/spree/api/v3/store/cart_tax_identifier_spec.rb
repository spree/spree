# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Cart Tax Identifier API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  include_context 'API v3 Store'

  let(:cart) { create(:cart_with_line_items, store: store, customer: user) }

  path '/api/v3/store/carts/{cart_id}/tax_identifier' do
    parameter name: :cart_id, in: :path, type: :string, required: true, description: 'Cart prefixed ID'

    patch 'Set the cart tax identifier' do
      tags 'Carts'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description <<~DESC
        Sets the tax registration this cart is taxed against, overriding the one on the
        customer's profile — for a buyer paying through a different company than the one
        on their account. Send both `kind` and `value` every time. The cart's totals are
        recalculated. Returns 201 when the cart had no override yet, 200 when it replaced one.
      DESC

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false
      parameter name: 'x-spree-token', in: :header, type: :string, required: false
      request_body_for

      response '201', 'tax identifier set (guest via cart token)' do
        let(:cart) { create(:cart_with_line_items, store: store, customer: nil) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { cart.token }
        let(:cart_id) { cart.prefixed_id }
        let(:body) { { kind: 'eu_vat', value: TaxIdentifierValidatorHelpers.eu_vat_number(0) } }

        schema '$ref' => '#/components/schemas/TaxIdentifier'

        run_test! do |_response|
          expect(cart.reload.tax_identifier).to be_present
        end
      end

      response '201', 'tax identifier set' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:cart_id) { cart.prefixed_id }
        let(:body) { { kind: 'eu_vat', value: TaxIdentifierValidatorHelpers.eu_vat_number(0) } }

        schema '$ref' => '#/components/schemas/TaxIdentifier'

        run_test! do |response|
          expect(JSON.parse(response.body)['kind']).to eq('eu_vat')
          expect(cart.reload.tax_identifier).to be_present
        end
      end
    end

    get 'Get the cart tax identifier' do
      tags 'Carts'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description <<~DESC
        The tax registration this cart is taxed against: the one set on the cart, otherwise the one on the
        customer's profile or their company. A registration set on the cart is readable with the cart token.
        One inherited from the customer or their company needs that customer's JWT. Returns 404 when no
        registration applies.
      DESC

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false,
                description: 'Bearer token for authenticated customers'
      parameter name: 'x-spree-token', in: :header, type: :string, required: false,
                description: 'Cart token for guest access'

      response '200', 'tax identifier set on the cart (guest via cart token)' do
        let(:cart) { create(:cart_with_line_items, store: store, customer: nil) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { cart.token }
        let(:cart_id) { cart.prefixed_id }

        before { create(:tax_identifier, owner: cart, kind: 'eu_vat', value: TaxIdentifierValidatorHelpers.eu_vat_number(1)) }

        schema '$ref' => '#/components/schemas/TaxIdentifier'

        run_test! do |response|
          expect(JSON.parse(response.body)['kind']).to eq('eu_vat')
        end
      end

      response '200', 'tax identifier inherited from the customer' do
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }
        let(:cart_id) { cart.prefixed_id }
        let!(:profile_tax_identifier) { create(:tax_identifier, owner: user, kind: 'eu_vat', value: TaxIdentifierValidatorHelpers.eu_vat_number(2)) }

        schema '$ref' => '#/components/schemas/TaxIdentifier'

        run_test! do |response|
          expect(JSON.parse(response.body)['value']).to eq(profile_tax_identifier.value)
        end
      end

      response '401', 'inherited from the customer, with the cart token alone' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { cart.token }
        let(:cart_id) { cart.prefixed_id }

        before { create(:tax_identifier, owner: user, kind: 'eu_vat', value: TaxIdentifierValidatorHelpers.eu_vat_number(2)) }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    delete 'Remove the cart tax identifier' do
      tags 'Carts'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description <<~DESC
        Removes the tax registration set on the cart, so the cart is taxed against the customer's own again.
        The cart's totals are recalculated. Returns 404 when the cart has no registration of its own.
      DESC

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false,
                description: 'Bearer token for authenticated customers'
      parameter name: 'x-spree-token', in: :header, type: :string, required: false,
                description: 'Cart token for guest access'

      response '204', 'tax identifier removed (guest via cart token)' do
        let(:cart) { create(:cart_with_line_items, store: store, customer: nil) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { cart.token }
        let(:cart_id) { cart.prefixed_id }

        before { create(:tax_identifier, owner: cart, kind: 'eu_vat', value: TaxIdentifierValidatorHelpers.eu_vat_number(1)) }

        run_test! { expect(cart.reload.tax_identifier).to be_nil }
      end

      response '204', 'tax identifier removed' do
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }
        let(:cart_id) { cart.prefixed_id }

        before { create(:tax_identifier, owner: cart, kind: 'eu_vat', value: TaxIdentifierValidatorHelpers.eu_vat_number(1)) }

        run_test! { expect(cart.reload.tax_identifier).to be_nil }
      end
    end
  end
end
