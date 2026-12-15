require 'spec_helper'

# The payment-provider step of an orders import, as the agent sees it.
RSpec.describe Spree::AgentTools::ProposeImportMapping do
  let(:store) { @default_store }
  let(:admin) { create(:admin_user) }
  let(:context) do
    Spree::AgentTools::Context.new(store: store, user: admin, ability: ability, request_headers: agent_headers_for(admin))
  end
  let(:ability) do
    Class.new do
      include CanCan::Ability

      def initialize = can(:manage, :all)
      def permission_keys = Spree.permissions.catalog_keys
    end.new
  end
  let!(:payment_method) { create(:check_payment_method, store: store) }
  let(:import) do
    csv = "number,placed_at,item_name,item_quantity,item_price,payment_gateway\n1001,2024-01-01,Mug,1,10,stripe\n1002,2024-01-02,Mug,1,10,paypal\n"
    Spree::Imports::Orders.new(store: store, user: admin).tap do |record|
      record.attachment.attach(io: StringIO.new(csv), filename: 'orders.csv', content_type: 'text/csv')
      record.save!
      Spree.import_start_mapping_workflow.call(import: record)
    end
  end

  it 'lists the providers still waiting for a decision' do
    result = Spree::AgentTools::DescribeImportMapping.new(context).call(id: import.prefixed_id)

    expect(result[:payment_providers]).to eq(%w[paypal stripe])
    expect(result[:unmapped_payment_providers]).to eq(%w[paypal stripe])
    expect(result[:payment_methods]).to include(id: payment_method.prefixed_id, name: payment_method.name)
  end

  it 'maps providers and starts the import once each is decided' do
    first = described_class.new(context).call(id: import.prefixed_id, mapping: {}, payment_gateways: { 'stripe' => payment_method.prefixed_id })
    expect(first[:unmapped_payment_providers]).to eq(['paypal'])
    expect(first[:status]).to eq('mapping')

    second = described_class.new(context).call(id: import.prefixed_id, mapping: {}, payment_gateways: { 'paypal' => 'record_only' })
    expect(second[:status]).to eq('completed_mapping')
    expect(import.reload.payment_gateways).to eq('stripe' => payment_method.prefixed_id, 'paypal' => 'record_only')
  end

  it 'refuses a payment method from another store' do
    foreign = create(:check_payment_method, store: create(:store))

    result = described_class.new(context).call(id: import.prefixed_id, mapping: {}, payment_gateways: { 'stripe' => foreign.prefixed_id })

    expect(result[:error]).to include('stripe')
  end
end

RSpec.describe Spree::AgentTools::RevertImport do
  let(:store) { @default_store }
  let(:admin) { create(:admin_user) }
  let(:context) do
    Spree::AgentTools::Context.new(store: store, user: admin, ability: ability, request_headers: agent_headers_for(admin))
  end
  let(:ability) do
    Class.new do
      include CanCan::Ability

      def initialize = can(:manage, :all)
      def permission_keys = Spree.permissions.catalog_keys
    end.new
  end
  let(:import) { create(:orders_import, store: store, user: admin, status: :completed, preferred_inline: true) }

  it 'reverts a completed orders import' do
    order = create_imported_order(variant: create(:variant, sku: 'TOOL-REVERT'), store: store, import: import)
    create(:import_row, import: import, row_number: 1, status: 'completed', item: order, data: '{}')

    result = described_class.new(context).call(id: import.prefixed_id)

    expect(result).to include(ok: true, status: 'reverted')
    expect(Spree::Order.exists?(order.id)).to be(false)
  end

  it 'refuses an import that cannot be reverted' do
    products_import = create(:product_import, store: store, user: admin, status: :completed)

    expect(described_class.new(context).call(id: products_import.prefixed_id)[:error]).to include('can be reverted')
  end
end
