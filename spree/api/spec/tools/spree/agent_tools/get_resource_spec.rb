require 'spec_helper'

RSpec.describe Spree::AgentTools::GetResource do
  subject(:tool) { described_class.new(context) }

  let(:store) { @default_store }
  let(:admin) { create(:admin_user) }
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
  let(:order) { create(:completed_order_with_totals, store: store) }

  it 'fetches an order by its number' do
    result = tool.call(resource: 'orders', id: order.number)

    expect(result.dig(:record, 'id')).to eq(order.prefixed_id)
  end

  it "fetches an order's change with the order's number as parent" do
    change = create(:requested_order_change, order: order)

    result = tool.call(resource: 'order_changes', id: change.prefixed_id, parent_id: order.number)

    expect(result.dig(:record, 'id')).to eq(change.prefixed_id)
  end

  it 'fetches a product by a slug it has since replaced' do
    product = create(:product, store: store, slug: 'linen-shirt')
    product.update!(slug: 'linen-overshirt')

    expect(tool.call(resource: 'products', id: 'linen-shirt').dig(:record, 'id')).to eq(product.prefixed_id)
  end

  it "does not fetch another store's order by number" do
    other = create(:completed_order_with_totals, store: create(:store, code: "other-#{SecureRandom.hex(4)}"))

    expect(tool.call(resource: 'orders', id: other.number)[:error]).to be_present
  end
end
