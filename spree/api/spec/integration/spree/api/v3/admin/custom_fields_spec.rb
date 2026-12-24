# frozen_string_literal: true

require 'swagger_helper'

# Product custom fields have their own spec (admin/products/custom_fields_spec.rb)
# with the write operations; these are the lists on every other parent.
RSpec.describe 'Admin Custom Fields API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let(:Authorization) { "Bearer #{admin_jwt_token}" }

  {
    'categories' => { tag: 'Categories', scope: :categories, label: 'category', parent: lambda {
      Spree::Category.create!(
        name: "Category #{SecureRandom.hex(3)}"
      )
    } },
    'collections' => { tag: 'Collections', scope: :collections, label: 'collection', parent: lambda {
      Spree::Collection.create!(
        name: "Collection #{SecureRandom.hex(3)}",
        store: store
      )
    } },
    'customers' => { tag: 'Customers', scope: :customers, label: 'customer', parent: lambda {
      Spree.customer_class.create!(
        email: "customer#{SecureRandom.hex(3)}@example.com",
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe'
      )
    } },
    'option_types' => { tag: 'Option Types', scope: :products, label: 'option type', parent: lambda {
      Spree::OptionType.create!(
        name: "option-type-#{SecureRandom.hex(3)}",
        label: "Option Type #{SecureRandom.hex(3)}"
      )
    } },
    'orders' => { tag: 'Orders', scope: :orders, label: 'order', parent: lambda {
      Spree::Order.create!(
        customer: spree_customers(:jane),
        store: store
      )
    } },
    'sellers' => { tag: 'Sellers', scope: :sellers, label: 'seller', parent: lambda {
      Spree::Seller.create!(
        name: "Seller #{SecureRandom.hex(3)}",
        store: store
      )
    } },
    'variants' => { tag: 'Variants', scope: :products, label: 'variant', parent: lambda {
      Spree::Variant.create!(
        product: spree_products(:shirt),
        sku: "SKU-#{SecureRandom.hex(3)}",
        prices: [{ currency: 'USD', amount: 19.99 }]
      )
    } },
    'promotions' => { tag: 'Promotions', scope: :promotions, label: 'promotion', parent: lambda {
      Spree::Promotion.create!(
        name: 'Promo',
        code: "CODE-#{SecureRandom.hex(3)}",
        starts_at: 1.hour.ago
      )
    } },
    'gift_cards' => { tag: 'Gift Cards', scope: :gift_cards, label: 'gift card', parent: lambda {
      Spree::GiftCard.create!(
        amount: 10
      )
    } },
    'store_credits' => { tag: 'Store Credits', scope: :store_credits, label: 'store credit', parent: lambda {
      Spree::StoreCredit.create!(
        customer: spree_customers(:sam),
        amount: 150,
        currency: 'USD',
        created_by: spree_admin_users(:admin)
      )
    } },
    'stock_transfers' => { tag: 'Stock Transfers', scope: :stock, label: 'stock transfer', parent: lambda {
      Spree::StockTransfer.create!(
        store: store, source_location: spree_stock_locations(:warehouse), destination_location: spree_stock_locations(:shop),
        items: [Spree::StockTransferItem.new(variant: spree_variants(:shirt), quantity_shipped: 5)]
      )
    } },
    'purchase_orders' => { tag: 'Purchase Orders', scope: :purchasing, label: 'purchase order', parent: lambda {
      Spree::PurchaseOrder.create!(
        store: store, supplier: Spree::Supplier.create!(name: 'Brooklyn Textiles'), destination_location: spree_stock_locations(:warehouse),
        items: [Spree::PurchaseOrderItem.new(variant: spree_variants(:shirt), quantity_ordered: 10, unit_cost: 12.5)]
      )
    } },
    'companies' => { tag: 'Companies', scope: :customers, label: 'company', parent: lambda {
      Spree::Company.create!(
        name: "Acme Corp #{SecureRandom.hex(3)}"
      )
    } },
    'payment_methods' => { tag: 'Payment Methods', scope: :settings, label: 'payment method', parent: lambda {
      Spree::PaymentMethod::Check.create!(
        name: "Check #{SecureRandom.hex(3)}"
      )
    } },
    'delivery_methods' => { tag: 'Delivery Settings', scope: :delivery_methods, label: 'delivery method', parent: lambda {
      Spree::DeliveryMethod.create!(
        name: "UPS Ground #{SecureRandom.hex(3)}",
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
      )
    } },
    'tax_rates' => { tag: 'Settings', scope: :settings, label: 'tax rate', parent: lambda {
      Spree::TaxRate.create!(
        tax_category: Spree::TaxCategory.create!(name: "Tax Category #{SecureRandom.hex(3)}"),
        name: "Tax Rate #{SecureRandom.hex(3)}",
        country_code: 'US',
        amount: 0.1
      )
    } },
    'product_types' => { tag: 'Product Types', scope: :product_types, label: 'product type', parent: lambda {
      Spree::ProductType.create!(
        name: "Baseball Cap #{SecureRandom.hex(3)}"
      )
    } },
    'media' => { tag: 'Media', scope: :media, label: 'media file', parent: lambda {
      Spree::Media.create!(
        attachment: attachable_fixture('thinking-cat.jpg')
      )
    } },
    'stores' => { tag: 'Settings', scope: :settings, label: 'store', parent: -> { store } },
    'returns' => { tag: 'Orders', scope: :orders, label: 'return', parent: lambda {
      fulfillment_item = spree_orders(:shipped).fulfillment_items.first
      Spree::Return.create!(
        order: spree_orders(:shipped), store: store, stock_location: spree_stock_locations(:warehouse),
        return_line_items: [
          Spree::ReturnLineItem.new(
            fulfillment_item: fulfillment_item, line_item: fulfillment_item.line_item, variant: fulfillment_item.variant, quantity: 1
          )
        ]
      )
    } },
    'exchanges' => { tag: 'Orders', scope: :orders, label: 'exchange', parent: lambda {
      fulfillment_item = spree_orders(:shipped).fulfillment_items.first
      replacement = Spree::Variant.create!(product: fulfillment_item.variant.product, prices: [{ currency: 'USD', amount: 19.99 }])
      Spree::Exchange.create!(
        order: spree_orders(:shipped), store: store, stock_location: spree_stock_locations(:warehouse),
        exchange_line_items: [
          Spree::ExchangeLineItem.new(
            fulfillment_item: fulfillment_item, line_item: fulfillment_item.line_item, original_variant: fulfillment_item.variant,
            new_variant: replacement, quantity: 1
          )
        ]
      )
    } },
    'claims' => { tag: 'Orders', scope: :orders, label: 'claim', parent: lambda {
      line_item = spree_orders(:shipped).line_items.first
      Spree::Claim.create!(
        order: spree_orders(:shipped), store: store,
        claim_line_items: [Spree::ClaimLineItem.new(line_item: line_item, variant: line_item.variant, quantity: 1, refund_amount: line_item.price)]
      )
    } },
    'fulfillments' => { tag: 'Fulfillments', scope: :fulfillments, label: 'fulfillment', parent: -> { spree_fulfillments(:placed) } },
    'option_values' => { tag: 'Option Types', scope: :products, label: 'option value', parent: lambda {
      Spree::OptionValue.create!(
        option_type: Spree::OptionType.create!(
          name: "option-type-#{SecureRandom.hex(3)}", label: "Option Type #{SecureRandom.hex(3)}"
        ),
        name: "option-value-#{SecureRandom.hex(3)}",
        label: "Option Value #{SecureRandom.hex(3)}"
      )
    } },
    'suppliers' => { tag: 'Suppliers', scope: :purchasing, label: 'supplier', parent: lambda {
      Spree::Supplier.create!(
        name: "Supplier #{SecureRandom.hex(3)}",
        contact_name: 'Dana Okafor',
        email: "supplier#{SecureRandom.hex(3)}@example.com",
        phone: '555-0100'
      )
    } }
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
            Spree::CustomFieldDefinition.create!(
              namespace: 'custom',
              storefront_visible: true,
              field_type: 'Spree::CustomFields::ShortText',
              key: 'title',
              label: 'Title',
              resource_type: parent.class.base_class.name
            )
          end
          let!(:custom_field) do
            Spree::CustomField.create!(
              type: 'Spree::CustomFields::ShortText',
              resource: parent,
              custom_field_definition: definition,
              value: 'wool'
            )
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
