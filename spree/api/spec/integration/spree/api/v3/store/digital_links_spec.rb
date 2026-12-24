# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Digital Links API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  use_record_fixtures

  include_context 'API v3 Store'

  let(:order) { spree_orders(:draft).tap { |order| order.update!(customer: user) } }
  let(:line_item) { order.line_items.first }
  let(:digital_asset) do
    Spree::DigitalAsset.create!(
      attachment: attachable_fixture('thinking-cat.jpg'),
      variant: line_item.variant
    )
  end
  let!(:digital_link) { Spree::DigitalLink.create!(digital_asset: digital_asset, line_item: line_item) }

  path '/api/v3/store/customers/me/digital_links' do
    get 'List my digital links' do
      tags 'Digital Links'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description "The signed-in customer's downloads in this store, newest first."

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      filter_parameters_for

      response '200', 'digital links listed' do
        let(:order) { spree_orders(:placed).tap { |order| order.update!(customer: user) } }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }

        schema SwaggerSchemaHelpers.paginated('DigitalLink')

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].map { |row| row['id'] }).to eq([digital_link.prefixed_id])
        end
      end
    end
  end

  path '/api/v3/store/digital_links/{token}' do
    get 'Download a digital product' do
      tags 'Digital Links'
      produces 'application/json'
      description <<~DESC
        Downloads a digital product file using the digital link token.
        The token is provided via the `download_url` field on digital links
        returned with order line items. No API key or authentication required —
        the token itself grants access.

        Responds with a redirect to a short-lived download URL; follow it to
        fetch the file. Each download increments the access counter. Downloads
        may be limited by the asset's own settings, falling back to the store's
        (number of downloads and/or time-based expiration).
      DESC

      parameter name: :token, in: :path, type: :string, required: true,
                description: 'Digital link token'

      response '302', 'redirect to the file download' do
        let(:token) { digital_link.token }

        run_test! do |response|
          expect(response.headers['Location']).to be_present
          expect(digital_link.reload.access_counter).to eq(1)
        end
      end

      response '403', 'download link expired or limit exceeded' do
        let(:token) { digital_link.token }

        before do
          store.update!(
            preferred_limit_digital_download_count: true,
            preferred_digital_asset_authorized_clicks: 1
          )
          digital_link.update_column(:access_counter, 1)
        end

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']['code']).to eq('digital_link_expired')
        end
      end

      response '404', 'digital link not found' do
        let(:token) { 'invalid_token' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
