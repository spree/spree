# frozen_string_literal: true

require 'swagger_helper'

# Product custom fields have their own spec (admin/products/custom_fields_spec.rb)
# with the write operations; these are the lists on every other parent.
RSpec.describe 'Admin Custom Fields API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  include_context 'API v3 Admin'

  let(:Authorization) { "Bearer #{admin_jwt_token}" }

  {
    'categories' => { tag: 'Categories', scope: :categories, label: 'category', parent: -> { create(:category) } },
    'collections' => { tag: 'Collections', scope: :collections, label: 'collection', parent: -> { create(:collection, store: store) } },
    'customers' => { tag: 'Customers', scope: :customers, label: 'customer', parent: -> { create(:user) } },
    'option_types' => { tag: 'Option Types', scope: :products, label: 'option type', parent: -> { create(:option_type) } },
    'orders' => { tag: 'Orders', scope: :orders, label: 'order', parent: -> { create(:order, store: store) } },
    'sellers' => { tag: 'Sellers', scope: :sellers, label: 'seller', parent: -> { create(:seller, store: store) } },
    'variants' => { tag: 'Variants', scope: :products, label: 'variant', parent: -> { create(:variant) } },
    'promotions' => { tag: 'Promotions', scope: :promotions, label: 'promotion', parent: -> { create(:promotion) } },
    'gift_cards' => { tag: 'Gift Cards', scope: :gift_cards, label: 'gift card', parent: -> { create(:gift_card) } },
    'store_credits' => { tag: 'Store Credits', scope: :store_credits, label: 'store credit', parent: -> { create(:store_credit) } },
    'stock_transfers' => { tag: 'Stock Transfers', scope: :stock, label: 'stock transfer', parent: -> { create(:stock_transfer) } },
    'purchase_orders' => { tag: 'Purchase Orders', scope: :purchasing, label: 'purchase order', parent: -> { create(:purchase_order) } },
    'companies' => { tag: 'Companies', scope: :customers, label: 'company', parent: -> { create(:company) } },
    'payment_methods' => { tag: 'Payment Methods', scope: :settings, label: 'payment method', parent: -> { create(:check_payment_method) } },
    'delivery_methods' => { tag: 'Delivery Settings', scope: :delivery_methods, label: 'delivery method', parent: -> { create(:delivery_method) } },
    'tax_rates' => { tag: 'Settings', scope: :settings, label: 'tax rate', parent: -> { create(:tax_rate) } },
    'product_types' => { tag: 'Product Types', scope: :product_types, label: 'product type', parent: -> { create(:product_type) } },
    'media' => { tag: 'Media', scope: :media, label: 'media file', parent: -> { create(:media) } },
    'stores' => { tag: 'Settings', scope: :settings, label: 'store', parent: -> { store } },
    'returns' => { tag: 'Orders', scope: :orders, label: 'return', parent: -> { create(:return) } },
    'exchanges' => { tag: 'Orders', scope: :orders, label: 'exchange', parent: -> { create(:exchange) } },
    'claims' => { tag: 'Orders', scope: :orders, label: 'claim', parent: -> { create(:claim) } },
    'fulfillments' => { tag: 'Fulfillments', scope: :fulfillments, label: 'fulfillment', parent: -> { create(:fulfillment) } },
    'option_values' => { tag: 'Option Types', scope: :products, label: 'option value', parent: -> { create(:option_value) } },
    'suppliers' => { tag: 'Suppliers', scope: :purchasing, label: 'supplier', parent: -> { create(:supplier) } }
  }.each do |segment, config|
    parent_param = :"#{segment.singularize}_id"

    path "/api/v3/admin/#{segment}/{#{parent_param}}/custom_fields" do
      get "List #{config[:label]} custom fields" do
        tags config[:tag]
        produces 'application/json'
        security [api_key: [], bearer_auth: []]
        description "Returns the #{config[:label]}'s custom field values."
        admin_scope :read, config[:scope]

        admin_sdk_example "#{segment.singularize.dasherize}-custom-fields/list"

        parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
        parameter name: :Authorization, in: :header, type: :string, required: true
        parameter name: parent_param, in: :path, type: :string, required: true
        parameter name: :expand, in: :query, type: :string, required: false,
                  description: 'Comma-separated associations to expand (e.g., custom_field_definition). Use dot notation for nested expand (max 4 levels).'
        parameter name: :fields, in: :query, type: :string, required: false,
                  description: 'Comma-separated list of fields to include (e.g., key,value,namespace). id is always included.'
        filter_parameters_for

        response '200', 'custom fields found' do
          let(:'x-spree-api-key') { secret_api_key.plaintext_token }
          let(:parent) { instance_exec(&config[:parent]) }
          let(:definition) do
            create(:custom_field_definition, :short_text_field, resource_type: parent.class.base_class.name)
          end
          let!(:custom_field) do
            create(:custom_field, resource: parent, custom_field_definition: definition, value: 'wool')
          end
          let(parent_param) { parent.prefixed_id }

          schema SwaggerSchemaHelpers.paginated('CustomField')

          run_test! do |response|
            data = JSON.parse(response.body)['data']
            expect(data.map { |record| record['id'] }).to eq([custom_field.prefixed_id])
          end
        end
      end
    end
  end
end
