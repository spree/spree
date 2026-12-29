require 'spec_helper'

RSpec.describe Spree::AgentTools::GetResource do
  use_record_fixtures

  subject(:tool) { described_class.new(context) }

  let(:store) { @default_store }
  let(:admin) { spree_admin_users(:admin) }
  let(:context) do
    Spree::AgentTools::Context.new(store: store, user: admin, ability: ability,
                                   request_headers: agent_headers_for(admin))
  end
  let(:ability) do
    Class.new do
      include CanCan::Ability

      def initialize = can(:manage, :all)
      def permission_keys = Spree.permissions.catalog_keys
    end.new
  end
  let(:order) { spree_orders(:placed) }

  it 'fetches an order by its number' do
    result = tool.call(resource: 'orders', id: order.number)

    expect(result.dig(:record, 'id')).to eq(order.prefixed_id)
  end

  # The tool's description said "line items" and agents sent the list as one
  # string; both were refused until the agent gave up.
  it "expands an order's items and payments sent as one comma-separated string" do
    result = tool.call(resource: 'orders', id: order.number, expand: ['items, payments'])

    expect(result[:record]).to include('items', 'payments')
  end

  it 'expands inside an expanded association with a dotted name' do
    result = tool.call(resource: 'orders', id: order.number, expand: ['items.variant'])

    expect(result[:error]).to be_nil
    expect(result.dig(:record, 'items').first).to include('variant')
  end

  it 'reads the list when it arrives JSON-encoded in one string' do
    result = tool.call(resource: 'orders', id: order.number, expand: ['["items", "payments"]'])

    expect(result[:record]).to include('items', 'payments')
  end

  it 'passes a nested expand through an association the item always includes' do
    order.line_items.first.variant.option_values << spree_option_values(:large)

    result = tool.call(resource: 'orders', id: order.number, expand: ['items.option_values.option_type'])

    expect(result[:error]).to be_nil
    expect(result.dig(:record, 'items').first['option_values'].first).to include('option_type')
  end

  it 'refuses a dotted name whose nested association the item does not offer' do
    result = tool.call(resource: 'orders', id: order.number, expand: ['items.nonexistent'])

    expect(result[:error]).to include('items.nonexistent (items offers')
    expect(result[:error]).to include('variant')
  end

  it 'refuses a dotted name whose first association is not offered' do
    result = tool.call(resource: 'orders', id: order.number, expand: ['line_items.variant'])

    expect(result[:error]).to include('line_items.variant')
    expect(result[:expandable]).to include('items')
  end

  it 'names the expandable associations when one is unknown' do
    result = tool.call(resource: 'orders', id: order.number, expand: ['line_items'])

    expect(result[:error]).to include('line_items')
    expect(result[:expandable]).to include('items', 'payments')
  end

  it "fetches an order's change with the order's number as parent" do
    change = Spree::OrderChange.create!(order: order, status: 'requested', requested_at: Time.current)
    line_item = order.line_items.first
    Spree::OrderChangeAction.create!(order_change: change, kind: 'update_item', line_item: line_item, quantity: line_item.quantity + 1)

    result = tool.call(resource: 'order_changes', id: change.prefixed_id, parent_id: order.number)

    expect(result.dig(:record, 'id')).to eq(change.prefixed_id)
  end

  it 'fetches a product by a slug it has since replaced' do
    product = spree_products(:shirt).tap { |product| product.update!(slug: 'linen-shirt') }
    product.update!(slug: 'linen-overshirt')

    expect(tool.call(resource: 'products', id: 'linen-shirt').dig(:record, 'id')).to eq(product.prefixed_id)
  end

  it "does not fetch another store's order by number" do
    other = spree_orders(:other_placed).tap { |order| order.update_columns(store_id: spree_stores(:other).id) }

    expect(tool.call(resource: 'orders', id: other.number)[:error]).to be_present
  end
end
