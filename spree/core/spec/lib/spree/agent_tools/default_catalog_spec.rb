require 'spec_helper'

# Each surface gets its own catalog: the storefront's twelve read tools on the
# store registry, the back office's on the admin one, never crossed.
RSpec.describe Spree::AgentTools::DefaultCatalog do
  def installed(audience)
    registry = Spree::AgentTools::Registry.new(audience: audience)
    described_class.install(registry)
    registry.instance_variable_get(:@tool_names)
  end

  it 'installs the storefront tools, and only those, on a store registry' do
    expect(installed(:store)).to eq(described_class::STOREFRONT_TOOLS)
    expect(described_class::STOREFRONT_TOOLS.size).to eq(12)
    expect(described_class::STOREFRONT_TOOLS.map(&:constantize).map(&:audience).uniq).to eq([:store])
  end

  it 'installs the back-office tools, and only those, on an admin registry' do
    expect(installed(:admin)).to eq(described_class::TOOLS)
    expect(installed(:admin) & described_class::STOREFRONT_TOOLS).to be_empty
  end
end
