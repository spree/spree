require 'spec_helper'

RSpec.describe Spree::Mcp::ToolAdapter do
  let(:api_key) do
    Spree::ApiKey.create!(
      name: 'API key 1',
      server_side: false,
      key_type: 'secret',
      scopes: ['write_all'],
      store: @default_store
    )
  end
  let(:context) { Spree::AgentTools::Context.new(store: @default_store, api_key: api_key) }

  # An extension's tool written before titles existed declares none.
  it 'offers a tool that declares no title, leaving the title out' do
    untitled = Class.new(Spree::AgentTool) do
      tool_name 'supplier_stock'
      description 'Current stock at a supplier, by SKU.'
    end

    offered = described_class.build(untitled.new(context)).to_h

    expect(offered).to include(name: 'supplier_stock', description: 'Current stock at a supplier, by SKU.')
    expect(offered).not_to have_key(:title)
  end
end
