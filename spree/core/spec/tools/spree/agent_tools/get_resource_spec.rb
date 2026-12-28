require 'spec_helper'

RSpec.describe Spree::AgentTools::GetResource do
  use_record_fixtures

  let(:context) { Spree::AgentTools::Context.new(store: @default_store, user: spree_admin_users(:admin), granted_scopes: []) }
  let(:tool) { described_class.new(context) }
  let(:entry) { instance_double(Spree::AgentTools::ResourceMap::Entry, key: 'orders', expandable_associations: %w[items payments]) }

  describe '#expansions' do
    it 'splits a comma-separated string into names' do
      expect(tool.expansions(entry, ['items, payments'])).to eq([%w[items payments], nil])
    end

    it 'refuses an unknown name, offering the expandable ones' do
      requested, refusal = tool.expansions(entry, ['line_items'])

      expect(requested).to be_nil
      expect(refusal).to include(error: 'orders cannot expand line_items.', expandable: %w[items payments])
    end

    it 'expands nothing when given no names' do
      expect(tool.expansions(entry, [' , '])).to eq([[], nil])
    end
  end
end
