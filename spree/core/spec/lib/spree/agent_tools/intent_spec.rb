require 'spec_helper'

RSpec.describe Spree::AgentTools::Intent do
  let(:tool_class) do
    Class.new(Spree::AgentTool) do
      tool_name 'supplier_stock'
      param :sku, required: true
    end
  end

  it 'adds an optional intent ahead of the tool\'s own parameters' do
    schema = described_class.add_to(tool_class)

    expect(schema['properties'].keys).to eq(%w[intent sku])
    expect(schema['required']).to eq(%w[sku])
  end

  it 'keeps the intent from a tool that does not declare one' do
    expect(described_class.strip(tool_class, { sku: 'A1', intent: 'Check stock' })).to eq(sku: 'A1')
  end

  it 'leaves a tool its own intent parameter' do
    tool_class.param :intent, description: 'Why the stock is wanted'

    expect(described_class.add_to(tool_class)['properties']['intent']['description']).to eq('Why the stock is wanted')
    expect(described_class.strip(tool_class, { sku: 'A1', intent: 'resale' })).to include(intent: 'resale')
  end

  it 'reads the intent onto one bounded line' do
    expect(described_class.read(intent: "Cancel\nthe order#{' x' * 400}").length).to eq(described_class::LIMIT)
    expect(described_class.read(intent: "Cancel\n  it")).to eq('Cancel it')
    expect(described_class.read(intent: 42)).to be_nil
  end
end
