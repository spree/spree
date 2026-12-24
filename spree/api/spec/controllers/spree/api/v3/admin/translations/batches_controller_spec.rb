require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Translations::BatchesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:product) { spree_products(:shirt).tap { |product| product.update!(name: 'Espresso Machine') } }
  let!(:option_type) { Spree::OptionType.create!(name: 'size', label: 'Size') }
  let!(:option_value) { Spree::OptionValue.create!(name: 'small', label: 'Small', option_type: option_type) }

  before do
    configure_supported_locales(store, %w[en de fr])
    request.headers.merge!(headers)
  end

  describe 'POST #create' do
    it 'upserts translations across multiple resource types in one request' do
      post :create, params: {
        translations: [
          { resource_type: 'product',      resource_id: product.prefixed_id,      values: { de: { name: 'Espressomaschine' } } },
          { resource_type: 'option_type',  resource_id: option_type.prefixed_id,  values: { de: { label: 'Größe' } } },
          { resource_type: 'option_value', resource_id: option_value.prefixed_id, values: { de: { label: 'Klein' } } }
        ]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].size).to eq(3)

      Mobility.with_locale(:de) do
        expect(product.reload.name).to eq('Espressomaschine')
        expect(option_type.reload.label).to eq('Größe')
        expect(option_value.reload.label).to eq('Klein')
      end
    end

    it 'is atomic: one invalid entry rolls back the whole batch' do
      post :create, params: {
        translations: [
          { resource_type: 'option_type',  resource_id: option_type.prefixed_id,  values: { de: { label: 'Größe' } } },
          # unsupported locale → 422, must roll back the option_type write above
          { resource_type: 'option_value', resource_id: option_value.prefixed_id, values: { es: { label: 'Pequeño' } } }
        ]
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      Mobility.with_locale(:de) { expect(option_type.reload.label).to eq('Size') }
    end

    it 'reports the offending entry index for an unknown resource type' do
      post :create, params: {
        translations: [
          { resource_type: 'product',  resource_id: product.prefixed_id, values: { de: { name: 'X' } } },
          { resource_type: 'unicorn',  resource_id: 'u_1',               values: { de: { name: 'Y' } } }
        ]
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['details']['translations']).to have_key('1')
    end

    it 'returns 404-equivalent 422 for a resource missing in the current store' do
      post :create, params: {
        translations: [
          { resource_type: 'product', resource_id: 'prod_NotReal', values: { de: { name: 'X' } } }
        ]
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    context 'with custom fields' do
      let(:definition) do
        Spree::CustomFieldDefinition.create!(
          store: store,
          namespace: 'custom',
          key: 'zone',
          label: 'Zone',
          field_type: 'Spree::CustomFields::Choice',
          resource_type: 'Spree::Product',
          validations: {
            choices: [{ value: 'a', label: 'Zone A' }, { value: 'b', label: 'Zone B' }, { value: 'c', label: 'Zone C' }]
          }
        )
      end
      let(:care) do
        Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          resource_type: 'Spree::Product',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::LongText',
          store: store,
          key: 'care',
          label: 'Care instructions'
        )
      end
      let(:care_value) { product.set_custom_field(care, 'Machine wash') }

      it 'translates a label, a choice and a value in one request' do
        post :create, params: {
          translations: [
            { resource_type: 'custom_field_definition', resource_id: definition.prefixed_id, values: { de: { label: 'Lagerzone' } } },
            { resource_type: 'custom_field_choice', resource_id: definition.choices.first.prefixed_id, values: { de: { label: 'Zone Nord' } } },
            { resource_type: 'custom_field', resource_id: care_value.prefixed_id, values: { de: { value: 'Maschinenwäsche' } } }
          ]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].pluck('resource_type')).to eq(%w[custom_field_definition custom_field_choice custom_field])
        expect(json_response['data'].last['translations']['de']).to include('value' => 'Maschinenwäsche')

        Mobility.with_locale(:de) do
          expect(definition.reload.label).to eq('Lagerzone')
          expect(definition.choices.first.label).to eq('Zone Nord')
          expect(care_value.reload.value).to eq('Maschinenwäsche')
        end
        expect(care_value.reload.value).to eq('Machine wash')
      end

      it 'refuses a value that is not text, naming the entry' do
        number = product.set_custom_field(Spree::CustomFieldDefinition.create!(
                                            namespace: 'custom',
                                            resource_type: 'Spree::Product',
                                            storefront_visible: true,
                                            field_type: 'Spree::CustomFields::Number',
                                            key: 'priority',
                                            label: 'Priority',
                                            store: store
                                          ), '5')

        post :create, params: {
          translations: [{ resource_type: 'custom_field', resource_id: number.prefixed_id, values: { de: { value: '6' } } }]
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['details']['translations']['0'].sole).to include('Priority cannot be translated')
      end

      it 'refuses a translation that breaks the rules of its field' do
        care.update!(validations: { max: 12 })

        post :create, params: {
          translations: [
            { resource_type: 'custom_field', resource_id: care_value.prefixed_id, values: { de: { value: 'Maschinenwäsche bei 30 Grad' } } }
          ]
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['message']).to include('too long')
      end

      it "refuses another store's value" do
        other_store = spree_stores(:other)
        foreign = Spree::Product.create!(
          name: 'Product 1',
          sku: 'PRODUCT-1',
          status: 'active',
          prices: [{ currency: 'USD', amount: 19.99 }],
          store: other_store
        ).set_custom_field(Spree::CustomFieldDefinition.create!(
                             namespace: 'custom',
                             key: 'custom_field_3',
                             label: 'Custom Field',
                             field_type: 'Spree::CustomFields::ShortText',
                             resource_type: 'Spree::Product',
                             storefront_visible: true,
                             store: other_store
                           ), 'x')

        post :create, params: {
          translations: [{ resource_type: 'custom_field', resource_id: foreign.prefixed_id, values: { de: { value: 'y' } } }]
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(foreign.reload.translations).to be_empty
      end

      # The editor of a category saves its name and its text fields together.
      context 'as staff who may write categories and nothing else' do
        let(:staffer) do
          Spree.admin_user_class.create!(email: 'staffer@example.com', password: 'secret123').tap do |user|
            Spree::RoleUser.create!(
              user: user,
              role: Spree::Role.create!(name: 'merchandiser', permissions: %w[write_categories], resource: store)
            )
          end
        end
        let(:headers) do
          { 'Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(staffer, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)}" }
        end
        let(:category) { Spree::Category.create!(store: store, name: 'Clothing') }
        let(:blurb) do
          Spree::CustomFieldDefinition.create!(
            namespace: 'custom',
            label: 'Custom Field',
            field_type: 'Spree::CustomFields::ShortText',
            storefront_visible: true,
            store: store,
            resource_type: 'Spree::Category',
            key: 'blurb'
          )
        end

        it "translates a category's value with its name, and is denied a product's" do
          category_value = category.set_custom_field(blurb, 'Everyday wear')

          post :create, params: {
            translations: [
              { resource_type: 'category', resource_id: category.prefixed_id, values: { de: { name: 'Kleidung' } } },
              { resource_type: 'custom_field', resource_id: category_value.prefixed_id, values: { de: { value: 'Für jeden Tag' } } }
            ]
          }, as: :json
          expect(response).to have_http_status(:ok)

          post :create, params: {
            translations: [{ resource_type: 'custom_field', resource_id: care_value.prefixed_id, values: { de: { value: 'X' } } }]
          }, as: :json
          expect(response).to have_http_status(:forbidden)
        end
      end

      # A value has no permission of its own: it is written with its record's.
      context 'with a key that grants write_products only' do
        let(:api_key) do
          Spree::ApiKey.create!(
            name: 'API key 1',
            server_side: false,
            key_type: 'secret',
            store: store,
            scopes: %w[write_products]
          )
        end
        let(:headers) { { 'x-spree-api-key' => api_key.plaintext_token } }

        it "translates a product's value" do
          post :create, params: {
            translations: [{ resource_type: 'custom_field', resource_id: care_value.prefixed_id, values: { de: { value: 'Maschinenwäsche' } } }]
          }, as: :json

          expect(response).to have_http_status(:ok)
        end

        it "is denied a settings record's value, a label and a choice, naming the permission" do
          note = Spree::CustomFieldDefinition.create!(
            namespace: 'custom',
            label: 'Custom Field',
            field_type: 'Spree::CustomFields::ShortText',
            storefront_visible: true,
            store: store,
            resource_type: 'Spree::TaxRate',
            key: 'note'
          )
          tax_note = Spree::TaxRate.create!(
            tax_category: Spree::TaxCategory.create!(name: 'Tax Category 1'),
            name: 'Tax Rate 1',
            country_code: 'US',
            amount: 0.1
          ).set_custom_field(note, 'Hi')

          records = { 'custom_field' => tax_note, 'custom_field_definition' => definition, 'custom_field_choice' => definition.choices.first }
          records.each do |type, record|
            field = type == 'custom_field' ? 'value' : 'label'
            post :create, params: {
              translations: [{ resource_type: type, resource_id: record.prefixed_id, values: { de: { field => 'X' } } }]
            }, as: :json

            expect(response).to have_http_status(:forbidden)
            expect(json_response.dig('error', 'details', 'required_scopes')).to eq(%w[write_settings])
          end
        end
      end
    end

    it 'rejects an empty batch' do
      post :create, params: { translations: [] }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'rejects a non-array translations param with 422, not a 500' do
      post :create, params: { translations: { resource_type: 'product' } }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'deletes a store translation cell with null' do
      store.upsert_translations('de' => { 'seo_title' => 'Kaffeeladen' })

      post :create, params: {
        translations: [{ resource_type: 'store', resource_id: store.prefixed_id, values: { de: { seo_title: nil } } }]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(Mobility.with_locale(:de) { store.reload.seo_title(fallback: false) }).to be_nil

      store.reload.upsert_translations('de' => { 'seo_title' => 'Kaffeehaus' })
      expect(Mobility.with_locale(:de) { store.reload.seo_title(fallback: false) }).to eq('Kaffeehaus')
    end
  end
end
