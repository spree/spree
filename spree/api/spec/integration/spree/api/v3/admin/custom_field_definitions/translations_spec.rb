# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Custom Field Definition Translations API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  include_context 'API v3 Admin'

  let!(:definition) do
    Spree::CustomFieldDefinition.create!(
      store: store, namespace: 'custom', key: 'zone', label: 'Zone', field_type: 'Spree::CustomFields::Choice',
      resource_type: 'Spree::Product', storefront_visible: true,
      validations: { choices: [{ value: 'a', label: 'Zone A' }, { value: 'b', label: 'Zone B' }, { value: 'c', label: 'Zone C' }] }
    )
  end
  let(:Authorization) { "Bearer #{admin_jwt_token}" }

  before { configure_supported_locales(store, %w[en de fr]) }

  path '/api/v3/admin/custom_field_definitions/{custom_field_definition_id}/translations' do
    let(:custom_field_definition_id) { definition.prefixed_id }

    get 'List custom field definition translations' do
      tags 'Custom Fields'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~TEXT.squish
        Returns the translation matrix for the definition: its label in the default locale and in every supported
        locale. A `choice` field lists each choice under `children`, as a `custom_field_choice` with a label of its own.
        Write translations with the batch endpoint, one entry per `resource_type` and `resource_id` returned here.
        A custom field's value is translated with the record it is on: read it from that record's translations,
        where text fields shoppers see are listed under `children` as `custom_field`.
      TEXT
      admin_scope :read, :settings

      admin_sdk_example 'custom-field-definition-translations/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :custom_field_definition_id, in: :path, type: :string, required: true

      response '200', 'translations found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        before do
          definition.upsert_translations('de' => { 'label' => 'Lagerzone' })
          definition.choices.first.upsert_translations('de' => { 'label' => 'Zone Nord' })
        end

        schema type: :object, properties: { data: { '$ref' => '#/components/schemas/ResourceTranslations' } }, required: %w[data]

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data['resource_type']).to eq('custom_field_definition')
          expect(data['translations']['de']['label']).to eq('Lagerzone')
          expect(data['children'].first['translations']['de']['label']).to eq('Zone Nord')
        end
      end
    end
  end
end
