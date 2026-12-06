require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Translations::BatchesController, type: :controller do
  render_views

  include_context 'API v3 Admin authenticated'

  let!(:product) { create(:product, name: 'Espresso Machine', store: store) }
  let!(:option_type) { create(:option_type, name: 'size', label: 'Size') }
  let!(:option_value) { create(:option_value, name: 'small', label: 'Small', option_type: option_type) }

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
      let(:definition) { create(:custom_field_definition, :choice_field, store: store) }
      let(:care) { create(:custom_field_definition, :long_text_field, store: store, key: 'care', label: 'Care instructions') }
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
        number = product.set_custom_field(create(:custom_field_definition, :number_field, store: store), '5')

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
        other_store = create(:store)
        foreign = create(:product, store: other_store).set_custom_field(create(:custom_field_definition, store: other_store), 'x')

        post :create, params: {
          translations: [{ resource_type: 'custom_field', resource_id: foreign.prefixed_id, values: { de: { value: 'y' } } }]
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(foreign.reload.translations).to be_empty
      end

      # The editor of a category saves its name and its text fields together.
      context 'as staff who may write categories and nothing else' do
        let(:staffer) do
          create(:admin_user, :without_admin_role).tap do |user|
            create(:role_user, user: user, role: create(:role, name: 'merchandiser', permissions: %w[write_categories], resource: store))
          end
        end
        let(:headers) do
          { 'Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(staffer, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)}" }
        end
        let(:category) { create(:category, store: store, name: 'Clothing') }
        let(:blurb) { create(:custom_field_definition, store: store, resource_type: 'Spree::Category', key: 'blurb') }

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
        let(:api_key) { create(:api_key, :secret, store: store, scopes: %w[write_products]) }
        let(:headers) { { 'x-spree-api-key' => api_key.plaintext_token } }

        it "translates a product's value" do
          post :create, params: {
            translations: [{ resource_type: 'custom_field', resource_id: care_value.prefixed_id, values: { de: { value: 'Maschinenwäsche' } } }]
          }, as: :json

          expect(response).to have_http_status(:ok)
        end

        it "is denied a settings record's value, a label and a choice, naming the permission" do
          note = create(:custom_field_definition, store: store, resource_type: 'Spree::TaxRate', key: 'note')
          tax_note = create(:tax_rate).set_custom_field(note, 'Hi')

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
