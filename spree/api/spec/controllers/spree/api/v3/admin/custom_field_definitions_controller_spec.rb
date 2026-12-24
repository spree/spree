require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::CustomFieldDefinitionsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:product_definition) do
    Spree::CustomFieldDefinition.create!(
      resource_type: 'Spree::Product',
      storefront_visible: true,
      field_type: 'Spree::CustomFields::ShortText',
      label: 'Title',
      namespace: 'specs',
      key: 'fabric'
    )
  end
  let!(:order_definition) do
    Spree::CustomFieldDefinition.create!(
      namespace: 'custom',
      field_type: 'Spree::CustomFields::ShortText',
      storefront_visible: true,
      resource_type: 'Spree::Order',
      key: 'order_notes',
      label: 'Order Notes'
    )
  end

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'returns all definitions across resource types' do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      keys = json_response['data'].map { |d| d['key'] }
      expect(keys).to include('fabric', order_definition.key)
    end

    # A plain update writes the default-language text, so that is what is read.
    it 'reads labels and choice labels in the default language, whatever language is asked for' do
      configure_supported_locales(store, %w[en de])
      zone = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'zone',
        label: 'Zone',
        field_type: 'Spree::CustomFields::Choice',
        resource_type: 'Spree::Product',
        validations: {
          choices: [{ value: 'a', label: 'Zone A' }, { value: 'b', label: 'Zone B' }, { value: 'c', label: 'Zone C' }]
        }
      )
      zone.upsert_translations('de' => { 'label' => 'Lagerzone' })
      zone.choices.first.upsert_translations('de' => { 'label' => 'Zone Nord' })
      request.headers['x-spree-locale'] = 'de'

      get :index, params: { q: { key_eq: 'zone' } }, as: :json

      definition = json_response['data'].sole
      expect(definition['label']).to eq('Zone')
      expect(definition['validations']['choices'].pluck('label')).to eq(['Zone A', 'Zone B', 'Zone C'])
    end

    it 'filters by resource_type shorthand via Ransack' do
      get :index, params: { q: { resource_type_eq: 'product' } }, as: :json

      expect(response).to have_http_status(:ok)
      types = json_response['data'].map { |d| d['resource_type'] }.uniq
      expect(types).to eq(['product'])
    end

    # Payments left the registry in 6.1. A store upgraded from 6.0 may still
    # hold definitions for them, which keep working until 6.6.
    context 'with a definition for a type that is no longer registered' do
      let!(:payment_definition) do
        Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          label: 'Custom Field',
          field_type: 'Spree::CustomFields::ShortText',
          storefront_visible: true,
          resource_type: 'Spree::Payment',
          key: 'bank_reference'
        )
      end

      it 'finds it by the name it is read under' do
        get :index, params: { q: { resource_type_eq: 'payment' } }, as: :json

        expect(json_response['data'].map { |d| [d['key'], d['resource_type']] }).to eq([%w[bank_reference payment]])
      end

      it 'edits it' do
        patch :update, params: { id: payment_definition.prefixed_id, label: 'Bank reference' }, as: :json

        expect(response).to have_http_status(:ok)
        expect(payment_definition.reload.label).to eq('Bank reference')
      end

      it 'does not offer the type for a new definition' do
        get :resource_types, as: :json

        expect(json_response['data'].pluck('resource_type')).not_to include('payment')
      end
    end

    it 'filters by field_type shorthand via Ransack' do
      get :index, params: { q: { field_type_in: %w[short_text] } }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data']).not_to be_empty
      expect(json_response['data'].map { |d| d['field_type'] }.uniq).to eq(['short_text'])
    end

    it 'exposes computed fields with their API names' do
      get :index, params: { q: { key_eq: 'fabric' } }, as: :json

      expect(response).to have_http_status(:ok)
      item = json_response['data'].find { |d| d['key'] == 'fabric' }
      expect(item).to include(
        'namespace' => 'specs',
        'field_type' => 'short_text',
        'storefront_visible' => true,
        'searchable' => false,
        'sortable' => false,
        'filter_key' => 'cf_specs_fabric'
      )
    end
  end

  describe 'POST #create' do
    let(:create_params) do
      {
        namespace: 'specs',
        key: 'origin',
        label: 'Country of Origin',
        field_type: 'short_text',
        resource_type: 'product',
        storefront_visible: true
      }
    end

    it 'creates a definition' do
      expect { post :create, params: create_params, as: :json }.
        to change(Spree::CustomFieldDefinition, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(json_response['key']).to eq('origin')
      expect(json_response['label']).to eq('Country of Origin')
      expect(json_response['field_type']).to eq('short_text')
      expect(json_response['storefront_visible']).to eq(true)
      expect(json_response['searchable']).to eq(false)
      expect(json_response['sortable']).to eq(false)
    end

    it 'persists searchable and sortable flags' do
      post :create, params: create_params.merge(searchable: true, sortable: true, key: 'material'), as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['searchable']).to eq(true)
      expect(json_response['sortable']).to eq(true)

      defn = Spree::CustomFieldDefinition.find_by_prefix_id(json_response['id'])
      expect(defn.searchable).to eq(true)
      expect(defn.sortable).to eq(true)
    end

    it 'persists collection_condition' do
      post :create, params: create_params.merge(collection_condition: true, key: 'weave'), as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['collection_condition']).to eq(true)
    end

    context 'with storefront_visible: false' do
      it 'persists storefront_visible as false' do
        post :create, params: create_params.merge(storefront_visible: false), as: :json

        expect(response).to have_http_status(:created)
        expect(json_response['storefront_visible']).to eq(false)

        defn = Spree::CustomFieldDefinition.find_by_prefix_id(json_response['id'])
        expect(defn.storefront_visible).to be(false)
      end
    end

    context 'with storefront_writable' do
      it 'lets shoppers write an order field' do
        post :create, params: create_params.merge(resource_type: 'order', storefront_writable: true), as: :json

        expect(response).to have_http_status(:created)
        expect(json_response['storefront_writable']).to eq(true)
      end

      it 'refuses it on a product field' do
        post :create, params: create_params.merge(storefront_writable: true), as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response.dig('error', 'details', 'storefront_writable')).to be_present
      end
    end

    context 'when key collides with an existing definition for the same resource type' do
      it 'returns 422' do
        post :create, params: create_params.merge(key: 'fabric'), as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    context 'when field_type is not a registered type' do
      it 'returns 422' do
        post :create, params: create_params.merge(field_type: 'Spree::CustomFields::FakeKind'), as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    context 'when resource_type is not registered' do
      it 'returns 422' do
        post :create, params: create_params.merge(resource_type: 'sasquatch'), as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end

      it 'still creates one for a type that left the registry, with a deprecation warning' do
        expect(Spree::Deprecation).to receive(:warn).with(/Custom fields on Spree::Payment are deprecated.*Spree 6.6/)

        post :create, params: create_params.merge(resource_type: 'payment'), as: :json

        expect(response).to have_http_status(:created)
      end
    end

    it 'defaults to hidden from the storefront' do
      post :create, params: create_params.except(:storefront_visible), as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['storefront_visible']).to eq(false)
    end

    it 'creates a choice field with its rules' do
      post :create,
           params: create_params.merge(
             key: 'zone', field_type: 'choice',
             validations: { required: true, multiple: true, choices: [{ value: 'a', label: 'Zone A' }, { value: 'b' }] }
           ),
           as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['validations']).to eq(
        'required' => true, 'min' => nil, 'max' => nil, 'regex' => nil, 'multiple' => true,
        'choices' => [{ 'value' => 'a', 'label' => 'Zone A' }, { 'value' => 'b', 'label' => 'b' }]
      )
    end

    it 'returns 422 naming a rule the field type does not take' do
      post :create, params: create_params.merge(field_type: 'boolean', validations: { max: 3 }), as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response.dig('error', 'details', 'validations')).to be_present
    end

    context 'when label is omitted' do
      it 'derives the name from the titleized key' do
        post :create, params: create_params.except(:label), as: :json

        expect(response).to have_http_status(:created)
        expect(json_response['label']).to eq('Origin')
      end
    end

    it 'silently drops the legacy `metafield_type` param' do
      # `metafield_type` was never an API key and is not permitted; sending one
      # is ignored, leaving the default type in place.
      post :create,
           params: create_params.merge(metafield_type: 'Spree::CustomFields::Number'),
           as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['field_type']).to eq('short_text')
    end

    it 'accepts the legacy class-name form on `field_type` writes' do
      # Back-compat: external integrations that wrote `Spree::CustomFields::*`
      # under the old API contract keep working. Writes are translated; reads
      # always emit the token form.
      post :create,
           params: create_params.merge(field_type: 'Spree::CustomFields::Number', key: 'priority'),
           as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['field_type']).to eq('number')
    end
  end

  describe 'PATCH #update' do
    it "updates the definition's label and visibility" do
      patch :update,
            params: {
              id: product_definition.prefixed_id,
              label: 'Fabric Composition',
              storefront_visible: false
            },
            as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['label']).to eq('Fabric Composition')
      expect(json_response['storefront_visible']).to eq(false)
      expect(product_definition.reload.storefront_visible).to be(false)
    end

    it 'replaces the rules, and null removes them' do
      patch :update, params: { id: product_definition.prefixed_id, validations: { min: 2, max: 40, regex: '[a-z ]+' } }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['validations']).to include('min' => 2, 'max' => 40, 'regex' => '[a-z ]+')

      patch :update, params: { id: product_definition.prefixed_id, validations: nil }, as: :json

      expect(response).to have_http_status(:ok)
      expect(product_definition.reload.validations).to be_nil
    end

    it 'returns 422 for a regex that is not a usable pattern' do
      patch :update, params: { id: product_definition.prefixed_id, validations: { regex: '(a)\\1' } }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response.dig('error', 'details', 'validations')).to be_present
    end

    it 'returns 422 when the request tries to change the field type or resource type' do
      patch :update, params: { id: product_definition.prefixed_id, field_type: 'number', resource_type: 'order' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response.dig('error', 'details').keys).to include('field_type', 'resource_type')
      expect(product_definition.reload.field_type).to eq('short_text')
    end

    it 'accepts an update that repeats the stored types' do
      patch :update, params: { id: product_definition.prefixed_id, field_type: 'short_text', label: 'Fabric' }, as: :json

      expect(response).to have_http_status(:ok)
    end
  end

  describe 'DELETE #destroy' do
    it 'destroys the definition and cascades to its custom fields' do
      product = spree_products(:shirt)
      Spree::CustomField.create!(
        type: 'Spree::CustomFields::ShortText',
        resource: product,
        custom_field_definition: product_definition,
        value: 'wool'
      )

      delete :destroy, params: { id: product_definition.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(Spree::CustomFieldDefinition.where(id: product_definition.id)).to be_empty
      expect(Spree::CustomField.where(custom_field_definition_id: product_definition.id)).to be_empty
    end
  end

  # Definitions are store-owned, so another store's schema is not readable,
  # editable or deletable through this endpoint — a cross-store id is simply
  # not found.
  describe 'store isolation' do
    let!(:other_store_definition) do
      Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        store: spree_stores(:other),
        namespace: 'specs',
        key: 'supplier'
      )
    end

    it 'omits another store\'s definitions from the listing' do
      get :index, as: :json

      keys = json_response['data'].map { |definition| definition['key'] }
      expect(keys).to include('fabric')
      expect(keys).not_to include('supplier')
    end

    it 'does not find another store\'s definition' do
      get :show, params: { id: other_store_definition.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it 'refuses to update another store\'s definition' do
      patch :update, params: { id: other_store_definition.prefixed_id, label: 'Taken' }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(other_store_definition.reload.label).not_to eq('Taken')
    end

    it 'refuses to destroy another store\'s definition' do
      delete :destroy, params: { id: other_store_definition.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(other_store_definition.reload).to be_present
    end

    it 'builds a created definition on the requesting store' do
      post :create,
           params: { namespace: 'specs', key: 'weave', field_type: 'short_text', resource_type: 'product' },
           as: :json

      expect(response).to have_http_status(:created)
      expect(store.custom_field_definitions.find_by(key: 'weave')).to be_present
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

    context 'with read_settings' do
      let(:granted_scope) { 'read_settings' }

      it 'allows index' do
        get :index, as: :json
        expect(response).to have_http_status(:ok)
      end

      it 'rejects writes' do
        post :create, params: { namespace: 'x', key: 'y', field_type: 'short_text', resource_type: 'product' }, as: :json
        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'with no relevant scope' do
      let(:granted_scope) { 'read_orders' }

      it 'rejects index with 403' do
        get :index, as: :json

        expect(response).to have_http_status(:forbidden)
      end
    end
  end

  describe 'GET #resource_types' do
    it 'offers everything the registry allows, not a list the dashboard carries' do
      get :resource_types, as: :json

      expect(response).to have_http_status(:ok)
      types = json_response['data']
      values = types.map { |t| t['resource_type'] }

      # A resource is offered because core registered it — sellers included,
      # which is what a marketplace needs to ask for a VAT number.
      expect(values).to include('seller', 'product', 'order', 'category')
      expect(values.size).to be > 6
      expect(values.grep(/::/)).to be_empty
    end

    it 'accepts the category type it offers, storing the class name' do
      post :create, params: {
        namespace: 'merch', key: 'aisle', label: 'Aisle',
        field_type: 'short_text', resource_type: 'category'
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['resource_type']).to eq('category')
      expect(Spree::CustomFieldDefinition.find_by_prefix_id!(json_response['id']).resource_type).to eq('Spree::Category')
    end

    it 'accepts a type it offered' do
      get :resource_types, as: :json
      seller_type = json_response['data'].find { |t| t['resource_type'] == 'seller' }

      post :create, params: {
        namespace: 'compliance', key: 'vat_number', label: 'VAT number',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: seller_type['resource_type']
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['resource_type']).to eq('seller')
    end
  end

end
