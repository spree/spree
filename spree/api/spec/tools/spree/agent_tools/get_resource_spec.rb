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
