require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::CustomFieldsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:product) { spree_products(:shirt) }
  let(:short_text_definition) do
    Spree::CustomFieldDefinition.create!(
      namespace: 'custom',
      resource_type: 'Spree::Product',
      storefront_visible: true,
      field_type: 'Spree::CustomFields::ShortText',
      key: 'title',
      label: 'Title'
    )
  end
  let(:long_text_definition) do
    Spree::CustomFieldDefinition.create!(
      namespace: 'custom',
      resource_type: 'Spree::Product',
      storefront_visible: true,
      field_type: 'Spree::CustomFields::LongText',
      key: 'description',
      label: 'Description'
    )
  end

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    let!(:custom_field) do
      Spree::CustomField.create!(
        type: 'Spree::CustomFields::ShortText',
        resource: product,
        custom_field_definition: short_text_definition,
        value: 'wool'
      )
    end

    it 'returns the parent custom fields' do
      get :index, params: { product_id: product.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data']).to be_an(Array)
      expect(json_response['data'].first['custom_field_definition_id']).to eq(short_text_definition.prefixed_id)
      expect(json_response['data'].first['value']).to eq('wool')
    end

    # A plain update writes the default-language text, so that is what is read.
    it 'reads the default-language label and value, whatever language is asked for' do
      configure_supported_locales(store, %w[en de])
      short_text_definition.upsert_translations('de' => { 'label' => 'Titel' })
      custom_field.upsert_translations('de' => { 'value' => 'Wolle' })
      request.headers['x-spree-locale'] = 'de'

      get :index, params: { product_id: product.prefixed_id }, as: :json

      expect(json_response['data'].sole).to include('label' => 'Title', 'value' => 'wool', 'display_value' => 'wool')
    end

    it 'returns 404 when the parent product does not exist' do
      get :index, params: { product_id: 'prod_NotARealId' }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it 'scopes the collection to the parent — sibling products are not returned' do
      other_product = spree_products(:cap)
      Spree::CustomField.create!(
        resource: other_product,
        custom_field_definition: long_text_definition,
        type: 'Spree::CustomFields::LongText',
        value: 'unrelated'
      )

      get :index, params: { product_id: product.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      values = json_response['data'].map { |cf| cf['value'] }
      expect(values).to contain_exactly('wool')
    end
  end

  describe 'POST #create' do
    let(:create_params) do
      {
        product_id: product.prefixed_id,
        custom_field_definition_id: short_text_definition.prefixed_id,
        value: 'wool'
      }
    end

    it 'creates a custom field on the parent' do
      expect { post :create, params: create_params, as: :json }.
        to change { product.custom_fields.count }.by(1)

      expect(response).to have_http_status(:created)
      expect(json_response['value']).to eq('wool')
      expect(json_response['custom_field_definition_id']).to eq(short_text_definition.prefixed_id)
    end

    context 'when custom_field_definition_id is missing' do
      it 'returns 422' do
        post :create, params: create_params.except(:custom_field_definition_id), as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    context 'when value is missing' do
      it 'returns 422' do
        post :create, params: create_params.merge(value: ''), as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    context 'when a custom field for the same definition already exists' do
      before do
        Spree::CustomField.create!(
          type: 'Spree::CustomFields::ShortText',
          resource: product,
          custom_field_definition: short_text_definition,
          value: 'cotton'
        )
      end

      it 'returns 422 (uniqueness on definition + resource)' do
        post :create, params: create_params, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    context 'when the parent does not exist' do
      it 'returns 404' do
        post :create, params: create_params.merge(product_id: 'prod_NotARealId'), as: :json

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'PATCH #update' do
    let!(:custom_field) do
      Spree::CustomField.create!(
        type: 'Spree::CustomFields::ShortText',
        resource: product,
        custom_field_definition: short_text_definition,
        value: 'wool'
      )
    end

    it "updates the custom field's value" do
      patch :update,
            params: { product_id: product.prefixed_id, id: custom_field.prefixed_id, value: 'cotton' },
            as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['value']).to eq('cotton')
      expect(custom_field.reload.value).to eq('cotton')
    end

    it 'ignores attempts to swap the linked definition' do
      patch :update,
            params: {
              product_id: product.prefixed_id,
              id: custom_field.prefixed_id,
              value: 'cotton',
              custom_field_definition_id: long_text_definition.prefixed_id
            },
            as: :json

      expect(response).to have_http_status(:ok)
      expect(custom_field.reload.custom_field_definition_id).to eq(short_text_definition.id)
    end

    it 'returns 404 when the custom field does not belong to the parent' do
      sibling = spree_products(:cap)
      foreign = Spree::CustomField.create!(
        resource: sibling,
        custom_field_definition: long_text_definition,
        type: 'Spree::CustomFields::LongText',
        value: 'foreign'
      )

      patch :update,
            params: { product_id: product.prefixed_id, id: foreign.prefixed_id, value: 'x' },
            as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'DELETE #destroy' do
    let!(:custom_field) do
      Spree::CustomField.create!(
        type: 'Spree::CustomFields::ShortText',
        resource: product,
        custom_field_definition: short_text_definition,
        value: 'wool'
      )
    end

    it 'destroys the custom field' do
      delete :destroy, params: { product_id: product.prefixed_id, id: custom_field.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(Spree::CustomField.where(id: custom_field.id)).to be_empty
    end

    it 'does not destroy a custom field that belongs to a sibling parent' do
      sibling = spree_products(:cap)
      foreign = Spree::CustomField.create!(
        resource: sibling,
        custom_field_definition: long_text_definition,
        type: 'Spree::CustomFields::LongText',
        value: 'foreign'
      )

      delete :destroy, params: { product_id: product.prefixed_id, id: foreign.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(Spree::CustomField.where(id: foreign.id)).to exist
    end
  end

  describe 'cross-store IDOR — a product in another store' do
    let(:other_store) { spree_stores(:other) }
    let(:other_product) { spree_products(:elsewhere) }
    # The other store's own definition: a record may only carry one from the
    # store that owns it, so this is the only shape the row can take.
    let(:other_store_definition) do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::ShortText',
        key: 'title',
        label: 'Title',
        store: other_store
      )
    end
    let!(:foreign_field) do
      Spree::CustomField.create!(
        type: 'Spree::CustomFields::ShortText',
        resource: other_product,
        custom_field_definition: other_store_definition,
        value: 'secret'
      )
    end

    it 'does not list custom fields of another store\'s product' do
      get :index, params: { product_id: other_product.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it 'does not create a custom field on another store\'s product' do
      expect {
        post :create,
             params: {
               product_id: other_product.prefixed_id,
               custom_field_definition_id: long_text_definition.prefixed_id,
               value: 'injected'
             },
             as: :json
      }.not_to change { other_product.custom_fields.count }

      expect(response).to have_http_status(:not_found)
    end

    it 'does not update a custom field on another store\'s product' do
      patch :update,
            params: { product_id: other_product.prefixed_id, id: foreign_field.prefixed_id, value: 'tampered' },
            as: :json

      expect(response).to have_http_status(:not_found)
      expect(foreign_field.reload.value).to eq('secret')
    end
  end

  describe 'API key scope enforcement' do
    let(:api_key) do
      Spree::ApiKey.create!(
        name: 'API key 1',
        server_side: false,
        key_type: 'secret',
        store: store,
        scopes: [granted_scope]
      )
    end
    let(:api_key_headers) { { 'x-spree-api-key' => api_key.plaintext_token } }
    let(:headers) { api_key_headers }

    context 'with a key that grants write_products' do
      let(:granted_scope) { 'write_products' }

      it 'allows creating a product custom field' do
        post :create,
             params: {
               product_id: product.prefixed_id,
               custom_field_definition_id: short_text_definition.prefixed_id,
               value: 'wool'
             },
             as: :json

        expect(response).to have_http_status(:created)
      end
    end

    context 'with a key that only grants read_products' do
      let(:granted_scope) { 'read_products' }

      it 'allows reading' do
        Spree::CustomField.create!(
          type: 'Spree::CustomFields::ShortText',
          resource: product,
          custom_field_definition: short_text_definition,
          value: 'wool'
        )

        get :index, params: { product_id: product.prefixed_id }, as: :json

        expect(response).to have_http_status(:ok)
      end

      it 'rejects writing with 403' do
        post :create,
             params: {
               product_id: product.prefixed_id,
               custom_field_definition_id: short_text_definition.prefixed_id,
               value: 'wool'
             },
             as: :json

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_scope']).to eq('write_products')
      end
    end

    context 'with a key that grants write_orders but not write_products' do
      let(:granted_scope) { 'write_orders' }

      it 'rejects with 403' do
        post :create,
             params: {
               product_id: product.prefixed_id,
               custom_field_definition_id: short_text_definition.prefixed_id,
               value: 'wool'
             },
             as: :json

        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'with a variant parent' do
      # Regression: `variant` / `option_type` parents used to resolve to the
      # ungrantable scope names `variants` / `option_types`, locking these
      # endpoints to *_all keys. Both fold into `products` now.
      let(:granted_scope) { 'write_products' }
      let(:variant) { spree_variants(:large_mug) }
      let(:variant_definition) do
        Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::ShortText',
          key: 'title',
          label: 'Title',
          resource_type: 'Spree::Variant'
        )
      end

      it 'allows creating a variant custom field with write_products' do
        post :create,
             params: {
               variant_id: variant.prefixed_id,
               custom_field_definition_id: variant_definition.prefixed_id,
               value: 'ribbed'
             },
             as: :json

        expect(response).to have_http_status(:created)
      end
    end

    context 'with a payment method parent' do
      # Shares the scope of the payment methods controller rather than an
      # ungrantable `payment_methods` one.
      let(:granted_scope) { 'write_settings' }
      let(:payment_method) { Spree::PaymentMethod::Check.create!(name: 'Check 1') }
      let(:payment_method_definition) do
        Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::ShortText',
          key: 'title',
          label: 'Title',
          resource_type: 'Spree::PaymentMethod'
        )
      end

      it 'gates by the settings scope' do
        post :create,
             params: {
               payment_method_id: payment_method.prefixed_id,
               custom_field_definition_id: payment_method_definition.prefixed_id,
               value: 'NET30'
             },
             as: :json

        expect(response).to have_http_status(:created)
      end
    end

    context 'with a category parent' do
      # Regression: the parent map keyed taxons by `category`, but the routes
      # expose `category_id` — category custom-field endpoints 404'd for
      # every caller until the `category` alias was added.
      let(:granted_scope) { 'write_categories' }
      let(:category) { Spree::Category.create!(name: 'Category 1') }
      let(:category_definition) do
        Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::ShortText',
          key: 'title',
          label: 'Title',
          resource_type: 'Spree::Category'
        )
      end

      it 'resolves the parent and gates by the categories scope' do
        post :create,
             params: {
               category_id: category.prefixed_id,
               custom_field_definition_id: category_definition.prefixed_id,
               value: 'summer'
             },
             as: :json

        expect(response).to have_http_status(:created)
      end
    end
  end
end
