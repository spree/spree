require 'spec_helper'

RSpec.describe Spree::AgentTools::DefaultCatalog do
  def installed(audience)
    registry = Spree::AgentTools::Registry.new(audience: audience)
    described_class.install(registry)
    registry.instance_variable_get(:@tool_names)
  end

  it 'installs the back-office tools on an admin registry' do
    expect(installed(:admin)).to eq(described_class::TOOLS)
  end

  # Tools for shoppers' agents are the @spree/agent-tools package's.
  it 'installs nothing on a store registry' do
    expect(installed(:store)).to be_empty
  end
end
