# Confirms the parent-from-route inference works for every first-class parent
# the route concern is applied to. One smoke test per parent is enough — the
# CRUD logic is covered by the products-scoped controller spec.
require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::CustomFieldsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  before { request.headers.merge!(headers) }

  shared_examples 'parent-from-route inference' do |param_key:, resource_type:, record:|
    let!(:parent) { instance_exec(&record) }
    let!(:definition) do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_1',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: resource_type
      )
    end
    let!(:custom_field) do
      Spree::CustomField.create!(
        resource: parent,
        custom_field_definition: definition,
        type: definition.field_type_class_name,
        value: 'value-for-parent'
      )
    end

    it 'returns the parent\'s custom fields' do
      get :index, params: { param_key => parent.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      values = json_response['data'].map { |cf| cf['value'] }
      expect(values).to include('value-for-parent')
    end
  end

  describe 'orders' do
    include_examples 'parent-from-route inference',
                     param_key: :order_id, resource_type: 'Spree::Order', record: -> { spree_orders(:empty) }
  end

  describe 'customers' do
    include_examples 'parent-from-route inference',
                     param_key: :customer_id, resource_type: Spree.customer_class.name, record: -> { spree_customers(:jane) }
  end

  describe 'variants' do
    include_examples 'parent-from-route inference',
                     param_key: :variant_id, resource_type: 'Spree::Variant', record: -> { spree_variants(:large_mug) }
  end

  {
    promotions: [:promotion_id, 'Spree::Promotion', -> { Spree::Promotion.create!(name: 'Promo', code: 'SAVE', store: store) }],
    gift_cards: [:gift_card_id, 'Spree::GiftCard', -> { Spree::GiftCard.create!(amount: 10, store: store) }],
    store_credits: [:store_credit_id, 'Spree::StoreCredit', lambda {
      Spree::StoreCredit.create!(customer: spree_customers(:jane), created_by: admin_user, amount: 150, currency: 'USD', store: store)
    }],
    stock_transfers: [:stock_transfer_id, 'Spree::StockTransfer', lambda {
      Spree::StockTransfer.create!(
        source_location: spree_stock_locations(:warehouse), destination_location: spree_stock_locations(:shop), store: store
      )
    }],
    purchase_orders: [:purchase_order_id, 'Spree::PurchaseOrder', lambda {
      Spree::PurchaseOrder.create!(
        supplier: Spree::Supplier.create!(name: 'Fabric Mill', store: store),
        destination_location: spree_stock_locations(:warehouse), store: store
      )
    }],
    companies: [:company_id, 'Spree::Company', -> { Spree::Company.create!(name: 'Acme', store: store) }],
    payment_methods: [:payment_method_id, 'Spree::PaymentMethod', -> { spree_payment_methods(:manual) }],
    delivery_methods: [:delivery_method_id, 'Spree::DeliveryMethod', -> { spree_delivery_methods(:ups) }],
    tax_rates: [:tax_rate_id, 'Spree::TaxRate', lambda {
      Spree::TaxRate.create!(name: 'Sales tax', amount: 0.1, country_code: 'US', tax_category: spree_tax_categories(:standard))
    }],
    product_types: [:product_type_id, 'Spree::ProductType', -> { Spree::ProductType.create!(name: 'Apparel', store: store) }],
    media: [:medium_id, 'Spree::Media', lambda {
      Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: spree_products(:shirt))
    }],
    returns: [:return_id, 'Spree::Return', lambda {
      Spree::Return.create!(
        order: spree_orders(:shipped), stock_location: spree_stock_locations(:warehouse), store: store,
        return_line_items_attributes: [{
          fulfillment_item: spree_fulfillment_items(:shipped), line_item: spree_line_items(:shipped), quantity: 1
        }]
      )
    }],
    exchanges: [:exchange_id, 'Spree::Exchange', lambda {
      Spree::Exchange.create!(
        order: spree_orders(:shipped), stock_location: spree_stock_locations(:warehouse), store: store,
        exchange_line_items_attributes: [{
          fulfillment_item: spree_fulfillment_items(:shipped), line_item: spree_line_items(:shipped),
          new_variant: spree_variants(:shirt), quantity: 1
        }]
      )
    }],
    claims: [:claim_id, 'Spree::Claim', lambda {
      Spree::Claim.create!(
        order: spree_orders(:shipped), store: store,
        claim_line_items_attributes: [{ line_item: spree_line_items(:shipped), quantity: 1 }]
      )
    }],
    fulfillments: [:fulfillment_id, 'Spree::Fulfillment', -> { spree_fulfillments(:draft) }],
    option_values: [:option_value_id, 'Spree::OptionValue', -> { spree_option_values(:large) }],
    suppliers: [:supplier_id, 'Spree::Supplier', -> { Spree::Supplier.create!(name: 'Fabric Mill', store: store) }]
  }.each do |name, (param_key, resource_type, record)|
    describe name.to_s do
      include_examples 'parent-from-route inference', param_key: param_key, resource_type: resource_type, record: record
    end
  end

  # A fulfillment and an option value reach their store through their order
  # and their option type, so the definition is checked against the request's
  # store rather than a `store_id` of their own.
  {
    fulfillment: ['Spree::Fulfillment', -> { spree_fulfillments(:draft) }],
    option_value: ['Spree::OptionValue', -> { spree_option_values(:large) }]
  }.each do |name, (resource_type, record)|
    describe "another store's definition on a #{name}" do
      let!(:parent) { instance_exec(&record) }
      let!(:foreign_definition) do
        Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          key: 'custom_field_2',
          label: 'Custom Field',
          field_type: 'Spree::CustomFields::ShortText',
          storefront_visible: true,
          resource_type: resource_type,
          store: spree_stores(:other)
        )
      end

      it 'is refused' do
        post :create,
             params: { "#{name}_id": parent.prefixed_id, custom_field_definition_id: foreign_definition.prefixed_id, value: 'x' },
             as: :json

        expect(response).to have_http_status(:not_found)
        expect(parent.custom_fields.reload).to be_empty
      end
    end
  end

  describe 'the store' do
    let!(:definition) do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_3',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Store'
      )
    end

    it 'writes custom fields on the current store' do
      post :create,
           params: { store_id: store.prefixed_id, custom_field_definition_id: definition.prefixed_id, value: 'EU' },
           as: :json

      expect(response).to have_http_status(:created)
      expect(store.custom_fields.pluck(:value)).to eq(['EU'])
    end

    it 'does not reach another store' do
      other_store = spree_stores(:other)

      get :index, params: { store_id: other_store.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  # `Spree::Base.for_store` answers nothing for a model the store has no
  # association for; the lookup refuses rather than searching every store's
  # records.
  describe 'a parent the store cannot scope' do
    let!(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'CODE-1', starts_at: 1.hour.ago) }

    before { allow(Spree::Promotion).to receive(:for_store).and_return(Spree::Promotion.none) }

    it 'returns not found' do
      get :index, params: { promotion_id: promotion.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  # Simulates the dev-mode class-reload condition where
  # `enabled_resources.include?(Spree.customer_class)` returns false because the
  # cached class reference goes stale after Zeitwerk reloads. The customer
  # route must still resolve in that case.
  describe 'when enabled_resources does not contain Spree.customer_class' do
    let!(:parent) { spree_customers(:jane) }
    let!(:definition) do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: Spree.customer_class.name,
        key: 'user_preference',
        label: 'User Preference'
      )
    end
    let!(:custom_field) do
      Spree::CustomField.create!(
        resource: parent,
        custom_field_definition: definition,
        type: definition.field_type_class_name,
        value: 'value-for-parent'
      )
    end

    before do
      @original_resources = Rails.application.config.spree.custom_fields.enabled_resources
      Rails.application.config.spree.custom_fields.enabled_resources = @original_resources - [Spree.customer_class]
    end

    after { Rails.application.config.spree.custom_fields.enabled_resources = @original_resources }

    it 'returns the customer\'s custom fields' do
      get :index, params: { customer_id: parent.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].map { |cf| cf['value'] }).to include('value-for-parent')
    end
  end
end
