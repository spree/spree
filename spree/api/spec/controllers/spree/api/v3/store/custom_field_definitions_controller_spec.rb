require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::CustomFieldDefinitionsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  before { request.headers['X-Spree-Api-Key'] = api_key.token }

  let!(:delivery_date) do
    Spree::CustomFieldDefinition.create!(
      storefront_visible: true,
      resource_type: 'Spree::Order',
      field_type: 'Spree::CustomFields::Date',
      key: 'delivery_date',
      store: store,
      namespace: 'checkout',
      label: 'Delivery date',
      storefront_writable: true,
      validations: { required: true, min: '2026-01-01' }
    )
  end
  let!(:gender) do
    Spree::CustomFieldDefinition.create!(
      store: store,
      namespace: 'profile',
      key: 'gender',
      label: 'Gender',
      field_type: 'Spree::CustomFields::Choice',
      resource_type: Spree.customer_class.name,
      storefront_visible: true,
      storefront_writable: true,
      validations: { choices: [{ value: 'a', label: 'Zone A' }, { value: 'b', label: 'Zone B' }, { value: 'c', label: 'Zone C' }] }
    )
  end

  describe 'GET #index' do
    subject { get :index }

    it_behaves_like 'a list without N+1 queries'

    it 'lists the fields shoppers fill in, with their rules' do
      subject

      expect(json_response['data'].pluck('full_key')).to contain_exactly('checkout.delivery_date', 'profile.gender')

      field = json_response['data'].find { |definition| definition['full_key'] == 'checkout.delivery_date' }
      expect(field).to include('id' => delivery_date.prefixed_id, 'namespace' => 'checkout', 'key' => 'delivery_date',
                               'label' => 'Delivery date', 'field_type' => 'date', 'resource_type' => 'order')
      expect(field['validations']).to include('required' => true, 'min' => '2026-01-01')
      expect(field).not_to include('storefront_visible', 'searchable', 'filter_key')
    end

    it 'filters by resource' do
      get :index, params: { q: { resource_type_eq: 'customer' } }

      field = json_response['data'].sole
      expect(field['full_key']).to eq('profile.gender')
      expect(field['validations']['choices'].first).to eq('value' => 'a', 'label' => 'Zone A')
    end

    context 'in another language' do
      before do
        configure_supported_locales(store, %w[en de fr])
        gender.upsert_translations('de' => { 'label' => 'Geschlecht' })
        gender.choices.first.upsert_translations('de' => { 'label' => 'Zone Nord' })
        request.headers['x-spree-locale'] = 'de'
      end

      it_behaves_like 'a list without N+1 queries'

      it 'reads labels and choice labels in it, falling back to the default language' do
        subject

        fields = json_response['data'].index_by { |definition| definition['full_key'] }
        expect(fields['profile.gender']['label']).to eq('Geschlecht')
        expect(fields['profile.gender']['validations']['choices'].pluck('label')).to eq(['Zone Nord', 'Zone B', 'Zone C'])
        expect(fields['checkout.delivery_date']['label']).to eq('Delivery date')
      end
    end

    it "never lists a field shoppers only read, an admin-only one, or another store's" do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Order',
        label: 'Order Notes',
        store: store,
        key: 'read_only'
      )
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Order',
        label: 'Order Notes',
        storefront_visible: false,
        store: store,
        key: 'internal'
      )
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Order',
        label: 'Order Notes',
        store: spree_stores(:other),
        key: 'foreign',
        storefront_writable: true
      )

      subject

      expect(json_response['data'].pluck('key')).to contain_exactly('delivery_date', 'gender')
    end

    it 'refuses filters that could reach other definitions' do
      get :index, params: { q: { storefront_writable_eq: false } }

      expect(json_response['data'].pluck('key')).to contain_exactly('delivery_date', 'gender')
    end
  end
end
