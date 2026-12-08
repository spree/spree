require 'spec_helper'

# Every registered type's Admin list answers `expand=custom_fields`, loading
# the values, their definitions and their choices once for the whole page.
RSpec.describe 'expand=custom_fields on Admin lists', type: :request do
  include_context 'API v3 Admin'

  let(:headers) { { 'X-Spree-Api-Key' => secret_api_key.plaintext_token } }

  # Type => the factory of its records and the list that returns them.
  lists = {
    'Spree::Category' => [:category, 'categories'],
    'Spree::Claim' => [:claim, 'claims'],
    'Spree::Collection' => [:collection, 'collections'],
    'Spree::Company' => [:company, 'companies'],
    'Spree::DeliveryMethod' => [:delivery_method, 'delivery_methods'],
    'Spree::Exchange' => [:exchange, 'exchanges'],
    'Spree::GiftCard' => [:gift_card, 'gift_cards'],
    'Spree::Media' => [:media, 'media'],
    'Spree::OptionType' => [:option_type, 'option_types'],
    'Spree::Order' => [:completed_order_with_totals, 'orders'],
    'Spree::PaymentMethod' => [:check_payment_method, 'payment_methods'],
    'Spree::Product' => [:product, 'products'],
    'Spree::ProductType' => [:product_type, 'product_types'],
    'Spree::Promotion' => [:promotion, 'promotions'],
    'Spree::PurchaseOrder' => [:purchase_order, 'purchase_orders'],
    'Spree::Return' => [:return, 'returns'],
    'Spree::Seller' => [:seller, 'sellers'],
    'Spree::StockTransfer' => [:stock_transfer, 'stock_transfers'],
    'Spree::StoreCredit' => [:store_credit, 'store_credits'],
    'Spree::Supplier' => [:supplier, 'suppliers'],
    'Spree::TaxRate' => [:tax_rate, 'tax_rates'],
    'Spree::Variant' => [:variant, 'variants'],
    Spree.customer_class.name => [:user, 'customers']
  }.freeze

  # Read under their order, or with their one record.
  nested = {
    'Spree::Fulfillment' => :fulfillments,
    'Spree::LineItem' => :items
  }.freeze
  without_a_list = %w[Spree::OptionValue Spree::Store].freeze

  def give_custom_field(records, resource_type)
    choices = [{ value: 'a', label: 'A' }, { value: 'b', label: 'B' }]
    definition = create(:custom_field_definition, resource_type: resource_type, field_type: 'choice', store: store,
                                                  validations: { choices: choices })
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

  lists.each do |resource_type, (factory, path)|
    it "returns the values of #{path} in one pass" do
      give_custom_field(create_list(factory, 2), resource_type)

      expect(listed_custom_fields(path).count(['a'])).to eq(2)
    end
  end

  nested.each do |resource_type, association|
    it "returns the values of an order's #{association} in one pass" do
      order = create(:completed_order_with_totals, line_items_count: 2, store: store)
      create(:fulfillment, order: order) if association == :fulfillments && order.fulfillments.size < 2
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
    option_type = create(:option_type)
    give_custom_field(create_list(:option_value, 2, option_type: option_type), 'Spree::OptionValue')

    get "/api/v3/admin/option_types/#{option_type.prefixed_id}", params: { expand: 'option_values.custom_fields' }, headers: headers

    values = response.parsed_body['option_values'].map { |value| value['custom_fields'].pluck('value') }
    expect(values).to eq([['a'], ['a']])
  end
end
