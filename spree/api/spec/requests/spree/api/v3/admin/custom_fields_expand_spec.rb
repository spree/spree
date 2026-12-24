require 'spec_helper'

# Every registered type's Admin list answers `expand=custom_fields`, loading
# the values, their definitions and their choices once for the whole page.
RSpec.describe 'expand=custom_fields on Admin lists', type: :request do
  use_record_fixtures

  include_context 'API v3 Admin'

  let(:headers) { { 'X-Spree-Api-Key' => secret_api_key.plaintext_token } }

  # Type => the list that returns its records, and two of them.
  lists = {
    'Spree::Category' => ['categories', -> { Array.new(2) { |index| Spree::Category.create!(name: "Category #{index}") } }],
    'Spree::Claim' => ['claims', -> { spree_orders(:shipped, :other_shipped).map { |order| create_claim(order) } }],
    'Spree::Collection' => ['collections', -> { Array.new(2) { |index| Spree::Collection.create!(name: "Collection #{index}") } }],
    'Spree::Company' => ['companies', -> { Array.new(2) { |index| Spree::Company.create!(name: "Company #{index}") } }],
    'Spree::DeliveryMethod' => ['delivery_methods', -> { spree_delivery_methods(:ups, :fedex) }],
    'Spree::Exchange' => ['exchanges', -> { spree_orders(:shipped, :other_shipped).map { |order| create_exchange(order) } }],
    'Spree::GiftCard' => ['gift_cards', -> { Array.new(2) { Spree::GiftCard.create!(amount: 10) } }],
    'Spree::Media' => ['media', -> { Array.new(2) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg')) } }],
    'Spree::OptionType' => ['option_types', lambda {
      Array.new(2) do |index|
        Spree::OptionType.create!(name: "option-#{index}", label: "Option #{index}")
      end
    }],
    'Spree::Order' => ['orders', -> { spree_orders(:placed, :other_placed) }],
    'Spree::PaymentMethod' => ['payment_methods', -> { spree_payment_methods(:manual, :credit_card) }],
    'Spree::Product' => ['products', -> { spree_products(:shirt, :cap) }],
    'Spree::ProductType' => ['product_types', -> { Array.new(2) { |index| Spree::ProductType.create!(name: "Product type #{index}") } }],
    'Spree::Promotion' => ['promotions', lambda {
      Array.new(2) do |index|
        Spree::Promotion.create!(name: "Promo #{index}", code: "PROMO#{index}", starts_at: 1.hour.ago)
      end
    }],
    'Spree::PurchaseOrder' => ['purchase_orders', -> { Array.new(2) { create_purchase_order } }],
    'Spree::Return' => ['returns', -> { spree_orders(:shipped, :other_shipped).map { |order| create_return(order) } }],
    'Spree::Seller' => ['sellers', -> { spree_sellers(:northwind, :lakeside) }],
    'Spree::StockTransfer' => ['stock_transfers', -> { Array.new(2) { create_stock_transfer } }],
    'Spree::StoreCredit' => ['store_credits', -> { spree_customers(:jane, :sam).map { |customer| create_store_credit(customer) } }],
    'Spree::Supplier' => ['suppliers', -> { Array.new(2) { |index| Spree::Supplier.create!(name: "Supplier #{index}") } }],
    'Spree::TaxRate' => ['tax_rates', lambda {
      Array.new(2) do |index|
        Spree::TaxRate.create!(name: "Tax #{index}", tax_category: Spree::TaxCategory.create!(name: "Tax Category #{index}"), country_code: 'US',
                               amount: 0.1)
      end
    }],
    'Spree::Variant' => ['variants', -> { spree_variants(:shirt, :cap) }],
    Spree.customer_class.name => ['customers', -> { spree_customers(:jane, :sam) }]
  }.freeze

  # Read under their order, or with their one record.
  nested = {
    'Spree::Fulfillment' => :fulfillments,
    'Spree::LineItem' => :items
  }.freeze
  without_a_list = %w[Spree::OptionValue Spree::Store].freeze

  def create_claim(order)
    line_item = order.line_items.first
    Spree::Claim.create!(
      order: order, store: store,
      claim_line_items: [Spree::ClaimLineItem.new(line_item: line_item, variant: line_item.variant, quantity: 1, refund_amount: line_item.price)]
    )
  end

  def create_exchange(order)
    fulfillment_item = order.fulfillment_items.first
    replacement = Spree::Variant.create!(product: fulfillment_item.variant.product, prices: [{ currency: 'USD', amount: 19.99 }])
    Spree::Exchange.create!(
      order: order, store: store, stock_location: spree_stock_locations(:warehouse),
      exchange_line_items: [
        Spree::ExchangeLineItem.new(
          fulfillment_item: fulfillment_item, line_item: fulfillment_item.line_item, original_variant: fulfillment_item.variant,
          new_variant: replacement, quantity: 1
        )
      ]
    )
  end

  def create_return(order)
    fulfillment_item = order.fulfillment_items.first
    Spree::Return.create!(
      order: order, store: store, stock_location: spree_stock_locations(:warehouse),
      return_line_items: [
        Spree::ReturnLineItem.new(
          fulfillment_item: fulfillment_item, line_item: fulfillment_item.line_item, variant: fulfillment_item.variant, quantity: 1
        )
      ]
    )
  end

  def create_purchase_order
    Spree::PurchaseOrder.create!(
      store: store, supplier: Spree::Supplier.find_or_create_by!(name: 'Brooklyn Textiles'), destination_location: spree_stock_locations(:warehouse),
      items: [Spree::PurchaseOrderItem.new(variant: spree_variants(:shirt), quantity_ordered: 10, unit_cost: 12.5)]
    )
  end

  def create_stock_transfer
    Spree::StockTransfer.create!(
      store: store, source_location: spree_stock_locations(:warehouse), destination_location: spree_stock_locations(:shop),
      items: [Spree::StockTransferItem.new(variant: spree_variants(:shirt), quantity_shipped: 5)]
    )
  end

  def create_store_credit(customer)
    Spree::StoreCredit.create!(store: store, customer: customer, amount: 150, currency: 'USD', created_by: spree_admin_users(:admin))
  end

  def give_custom_field(records, resource_type)
    choices = [{ value: 'a', label: 'A' }, { value: 'b', label: 'B' }]
    definition = Spree::CustomFieldDefinition.create!(
      namespace: 'custom',
      key: "custom_field_#{SecureRandom.hex(3)}",
      label: 'Custom Field',
      storefront_visible: true,
      resource_type: resource_type,
      field_type: 'choice',
      store: store,
      validations: { choices: choices }
    )
    records.each { |record| record.set_custom_field(definition, 'a') }
  end

  def listed_custom_fields(path)
    get "/api/v3/admin/#{path}", params: { expand: 'custom_fields', limit: 100 }, headers: headers

    expect(response).to have_http_status(:ok)
    response.parsed_body['data'].map { |row| row.fetch('custom_fields').pluck('value') }
  end

  it 'covers every registered type' do
    expect(Spree.custom_fields.enabled_resources.map(&:name)).to match_array(lists.keys + nested.keys + without_a_list)
  end

  lists.each do |resource_type, (path, records)|
    it "returns the values of #{path} in one pass" do
      give_custom_field(instance_exec(&records), resource_type)

      expect(listed_custom_fields(path).count(['a'])).to eq(2)
    end
  end

  nested.each do |resource_type, association|
    it "returns the values of an order's #{association} in one pass" do
      order = spree_orders(:placed_pair)
      if association == :fulfillments && order.fulfillments.size < 2
        Spree::Fulfillment.create!(order: order,
                                   stock_location: spree_stock_locations(:warehouse))
      end
      records = association == :items ? order.line_items : order.fulfillments.reload
      give_custom_field(records, resource_type)

      expect(listed_custom_fields("orders/#{order.prefixed_id}/#{association}").count(['a'])).to eq(records.size)
    end
  end

  it 'returns the store\'s own values' do
    give_custom_field([store], 'Spree::Store')

    get '/api/v3/admin/store', params: { expand: 'custom_fields' }, headers: headers

    expect(response.parsed_body['custom_fields'].pluck('value')).to eq(['a'])
  end

  it 'returns option values\' own values with their option type' do
    option_type = Spree::OptionType.create!(name: 'option-type-1', label: 'Option Type 1')
    give_custom_field(Array.new(2) do
      Spree::OptionValue.create!(name: "option-value-#{SecureRandom.hex(3)}", label: "Option Value #{SecureRandom.hex(3)}", option_type: option_type)
    end, 'Spree::OptionValue')

    get "/api/v3/admin/option_types/#{option_type.prefixed_id}", params: { expand: 'option_values.custom_fields' }, headers: headers

    values = response.parsed_body['option_values'].map { |value| value['custom_fields'].pluck('value') }
    expect(values).to eq([['a'], ['a']])
  end
end
