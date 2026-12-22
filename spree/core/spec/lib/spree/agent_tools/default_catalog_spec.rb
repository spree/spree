require 'spec_helper'

RSpec.describe Spree::AgentTools::DefaultCatalog do
  it 'installs the back-office tools' do
    registry = Spree::AgentTools::Registry.new
    described_class.install(registry)

    expect(registry.instance_variable_get(:@tool_names)).to eq(described_class::TOOLS)
  end
end
